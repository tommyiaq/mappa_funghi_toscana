import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import '../constants/app_constants.dart';
import '../models/cloud_spot.dart';
import '../models/mushroom_species.dart';
import '../services/species_service.dart';
import '../widgets/rainfall_webview.dart';
import 'package:url_launcher/url_launcher.dart';

/// The icon for one species: remote image when the data repo provides one,
/// the bundled asset when it does not or cannot be fetched, and a plain pin
/// in the species colour when there is neither.
///
/// The bundled fallback matters: it is what keeps the two shipped species
/// drawing with no network, and what covers a bad URL in the JSON.
Widget speciesIcon(MushroomSpecies? species, {double size = 30}) {
  final pin = Icon(Icons.location_on,
      color: species?.color ?? Colors.red, size: size);
  if (species == null) return pin;

  final asset = species.iconAsset;
  final bundled =
      asset == null ? pin : Image.asset(asset, width: size, height: size);

  // Already-decoded bytes, fetched once by SpeciesService and served from
  // disk afterwards. Drawn straight from memory: a couple of hundred markers
  // each holding its own Image.network would be far more expensive, and
  // would go to the network again on every launch.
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

/// Spots of one species that should actually be drawn.
///
/// Archivio passes species: null -- there it is a rainfall explorer, so it
/// uses a deliberately low bar, no species threshold and no fruiting filter.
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

/// Archivio's markers: one species-less pin per station.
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

/// Groups the qualifying spots by station, keeping the species in JSON order.
///
/// Pure, so the merging can be tested without a map or a BuildContext: this
/// is where a station showing several species becomes one stacked marker
/// instead of several drawn exactly on top of each other.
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

/// Home's markers: ONE per station, carrying every species that qualifies
/// there.
///
/// Each species used to produce its own marker, all at the same station
/// coordinates, so they sat exactly on top of one another and only the last
/// one drawn was visible. Here they are stacked instead: the first species in
/// the JSON is drawn largest and furthest back, each following one smaller
/// and in front. Reordering the JSON reorders the stack -- no code change.
List<Marker> buildCombinedMarkers({
  required List<MushroomSpecies> species,
  required Map<String, List<CloudSpot>> spotsBySpecies,
  required BuildContext context,
}) {
  final byStation = groupSpotsByStation(
      species: species, spotsBySpecies: spotsBySpecies);
  // 25 is the size markers have always been; the stack must not make the
  // common single-species marker any bigger than it was.
  const base = 25.0;
  const step = 7.0; // how far each smaller icon sits forward

  return [
    for (final entry in byStation.entries)
      () {
        final here = entry.value;
        final width = base + step * (here.length - 1);
        return Marker(
          point: here.first.value.position,
          width: width,
          height: base,
          child: GestureDetector(
            onTap: () => _showStationDialog(
                context, [for (final e in here) MapEntry(e.key, e.value)]),
            // ExcludeSemantics so the GestureDetector stays a leaf and is
            // reported as a button, like the single-species markers: the two
            // images would otherwise become child nodes and the tappable
            // marker would lose its role.
            //
            // The SizedBox is load-bearing too: a Stack whose children are
            // all Positioned collapses to zero under loose constraints, and
            // flutter_map does not impose tight ones.
            child: ExcludeSemantics(
              child: SizedBox(
                width: width,
                height: base,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (int i = 0; i < here.length; i++)
                      Positioned(
                        left: i * step,
                        bottom: 0,
                        // Shrink by a fifth each step but never below half,
                        // or a fourth species would be too small to tell.
                        child: speciesIcon(here[i].key,
                            size: base * (1 - 0.2 * i).clamp(0.5, 1.0)),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      }(),
  ];
}

/// One station's card. Lists every species that qualifies there, because
/// each has its own rain window and therefore its own cumulato.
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

/// One line per species in a shared station card.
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

/// Helper method to build station information widgets
/// [showCumulato] is false when several species share the station: their rain
/// totals and temperatures differ per species and are listed per row below, so
/// repeating the first one's here would read as the station's own.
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

/// Helper method to build the Maps button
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

/// Helper method to build the rainfall data button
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
