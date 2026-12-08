import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../constants/app_constants.dart';
import '../models/cloud_spot.dart';
import '../models/mushroom_species.dart';
import '../services/species_service.dart';
import '../services/csv_service.dart';
import '../utils/marker_utils.dart';
import '../widgets/mushroom_selector.dart';
import '../widgets/day_selector.dart';
import '../widgets/date_range_selector.dart';
import '../widgets/gradient_cloud_image.dart';

class MapView extends StatefulWidget {
  final bool isArchivio;
  
  const MapView({
    super.key,
    this.isArchivio = false,
  });

  @override
  State<MapView> createState() => _MapViewState();
}

class _MapViewState extends State<MapView> {
  // Data state
  List<String> availableDates = [];
  String? startDate;
  String? endDate;
  DateTime? minCsvDate;
  DateTime? maxCsvDate;

  // Mushroom selection state. The species come from the data repo, so the
  // list length is only known once they have loaded -- it starts empty rather
  // than assuming the two that used to be hard-coded.
  List<MushroomSpecies> species = [];
  List<bool> selectedMushrooms = [];

  // Day selection state for Home
  int selectedDayIndex = 0;

  // Map data. Spots stay per species, because each draws its own coloured
  // overlay; markers are one flat list, because a station showing several
  // species gets ONE combined marker rather than several stacked exactly on
  // top of each other.
  Map<String, List<CloudSpot>> mushroomSpots = {};
  List<Marker> markers = [];

  // Debounce timer
  Timer? _debounceDayPicker;

  /// True while a load is in flight. Without this the "no spots" message would
  /// flash on every reload, because the marker map is empty until the fetch
  /// and filtering finish.
  bool _isLoading = true;

  /// Only true once a load has been running long enough to be worth showing.
  /// Recomputing from data already in memory takes a few milliseconds, and a
  /// bar that flashes on every day change reads as slower, not faster.
  bool _showProgress = false;
  Timer? _progressTimer;

  static const Duration _progressDelay = Duration(milliseconds: 300);

  @override
  void initState() {
    super.initState();
    _initializeData();
  }

  @override
  void dispose() {
    _debounceDayPicker?.cancel();
    _progressTimer?.cancel();
    super.dispose();
  }

  Future<void> _initializeData() async {
    // Species first: the selector and every load below are driven by them.
    // SpeciesService falls back to the built-in list, so this never leaves
    // the map without species.
    final loaded = await SpeciesService.active();
    final dateInfo = await CsvService.getAvailableDatesAndRange();
    if (!mounted) return;
    setState(() {
      species = loaded;
      selectedMushrooms = List<bool>.filled(loaded.length, true);
      availableDates = dateInfo.availableDates;
      minCsvDate = dateInfo.minDate;
      maxCsvDate = dateInfo.maxDate;
      startDate = dateInfo.availableDates.first;
      endDate = dateInfo.availableDates.first;
    });
    await _loadAndSetClouds();
  }

  Future<void> _loadAndSetClouds() async {
    if (mounted) setState(() => _isLoading = true);
    _progressTimer?.cancel();
    _progressTimer = Timer(_progressDelay, () {
      if (mounted && _isLoading) setState(() => _showProgress = true);
    });
    try {
      if (widget.isArchivio) {
        await _loadArchivioData();
      } else {
        await _loadHomeData();
      }
    } finally {
      _progressTimer?.cancel();
      if (mounted) {
        setState(() {
          _isLoading = false;
          _showProgress = false;
        });
      }
    }
  }

  /// Home only. An empty map there is a real prediction -- nowhere in Tuscany
  /// currently satisfies the rain and temperature windows -- so it is worth
  /// saying out loud instead of leaving the user on a bare map. Archivio stays
  /// silent: an empty result there just means the range the user chose had
  /// little rain, which is an answer in itself.
  bool get _showNoSpotsMessage {
    if (widget.isArchivio || _isLoading) return false;
    // Unchecking every mushroom is not a prediction of absence.
    if (!selectedMushrooms.contains(true)) return false;
    return markers.isEmpty;
  }

  Future<void> _loadArchivioData() async {
    if (startDate == null || endDate == null) return;
    
    // Archivio is species-agnostic: it shows rainfall, so it asks for no
    // species and applies no fruiting filter.
    final cloudSpots = await CsvService.loadCloudSpots(
      startDate!,
      endDate!,
      isArchivio: true,
    );
    if (!mounted) return;
    setState(() {
      mushroomSpots = {'pioggia': cloudSpots};
      markers = buildMarkers(
        spots: cloudSpots,
        species: null,
        isArchivio: widget.isArchivio,
        context: context,
      );
    });
  }

  Future<void> _loadHomeData() async {
    final now = DateTime.now();
    final selectedDate = now.add(Duration(days: selectedDayIndex));
    Map<String, List<CloudSpot>> newSpots = {};
    final List<MushroomSpecies> shown = [];

    for (int i = 0; i < species.length; i++) {
      if (i >= selectedMushrooms.length || !selectedMushrooms[i]) continue;

      final s = species[i];

      // The rain window is now per station (heat slides it later), so there is
      // no single range to validate up front. The target day itself need not be
      // in the data either -- the selector offers six days ahead -- so the
      // service locates it by date arithmetic and clamps the window.
      final spots = await CsvService.loadCloudSpotsForDate(selectedDate, s);

      newSpots[s.id] = spots;
      shown.add(s);
    }

    if (!mounted) return;

    // Only the combinations actually on screen, so a map showing porcini
    // alone never downloads the other thirty images.
    final byStation =
        groupSpotsByStation(species: shown, spotsBySpecies: newSpots);
    await SpeciesService.preloadComposites([
      for (final here in byStation.values)
        combinationKey([for (final e in here) e.key]),
    ]);
    if (!mounted) return;

    // Built in one pass so stations carrying several species are merged into
    // a single stacked marker.
    final combined = buildCombinedMarkers(
      species: shown,
      spotsBySpecies: newSpots,
      context: context,
    );
    setState(() {
      mushroomSpots = newSpots;
      markers = combined;
    });
  }

  void _onMushroomSelectionChanged(List<bool> newSelection) {
    setState(() {
      selectedMushrooms.setAll(0, newSelection);
    });
    _loadAndSetClouds();
  }

  void _onDayChanged(int dayIndex) {
    setState(() {
      selectedDayIndex = dayIndex;
    });
    
    _debounceDayPicker?.cancel();
    _debounceDayPicker = Timer(AppConstants.debounceDelay, () {
      _loadAndSetClouds();
    });
  }

  void _onDateRangeChanged(String newStartDate, String newEndDate) {
    setState(() {
      startDate = newStartDate;
      endDate = newEndDate;
    });
    _loadAndSetClouds();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Scaffold(
        body: Column(
          children: [
            _buildControls(),
            _buildMap(),
          ],
        ),
      ),
    );
  }

  Widget _buildControls() {
    if (!widget.isArchivio) {
      return _buildHomeControls();
    } else {
      return _buildArchivioControls();
    }
  }

  Widget _buildHomeControls() {
    return Padding(
      padding: AppConstants.defaultPadding,
      child: Row(
        children: [
          Expanded(
            child: MushroomSelector(
              mushroomTypes: [for (final s in species) s.name],
              selectedMushrooms: selectedMushrooms,
              onSelectionChanged: _onMushroomSelectionChanged,
            ),
          ),
          const SizedBox(width: AppConstants.spacingLarge),
          Expanded(
            child: DaySelector(
              selectedDayIndex: selectedDayIndex,
              onDayChanged: _onDayChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildArchivioControls() {
    if (minCsvDate == null || maxCsvDate == null) {
      return const Padding(
        padding: AppConstants.defaultPadding,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    
    return Padding(
      padding: AppConstants.defaultPadding,
      child: DateRangeSelector(
        startDate: startDate,
        endDate: endDate,
        minCsvDate: minCsvDate!,
        maxCsvDate: maxCsvDate!,
        availableDates: availableDates,
        onDateRangeChanged: _onDateRangeChanged,
      ),
    );
  }

  Widget _buildMap() {
    return Expanded(
      child: Stack(
        children: [
          _buildFlutterMap(),
          if (_showProgress)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 3),
            ),
          if (_showNoSpotsMessage) _buildNoSpotsMessage(),
        ],
      ),
    );
  }

  Widget _buildNoSpotsMessage() {
    final theme = Theme.of(context);
    return IgnorePointer(
      child: Center(
        child: Container(
          margin: AppConstants.defaultPadding,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withValues(alpha: 0.92),
            borderRadius: BorderRadius.circular(12),
            boxShadow: const [
              BoxShadow(color: Colors.black26, blurRadius: 6, offset: Offset(0, 2)),
            ],
          ),
          child: Text(
            'Il modello non predice presenza di funghi in Toscana',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
        ),
      ),
    );
  }

  Widget _buildFlutterMap() {
    return FlutterMap(
      options: const MapOptions(
        initialCenter:
            LatLng(AppConstants.defaultMapLatitude, AppConstants.defaultMapLongitude),
        initialZoom: AppConstants.defaultMapZoom,
      ),
      children: [
        TileLayer(
          urlTemplate: AppConstants.mapTileUrlTemplate,
          userAgentPackageName: AppConstants.userAgentPackageName,
        ),
        _buildOverlayLayer(),
        _buildMarkerLayer(),
      ],
    );
  }

  /// One gradient per STATION, not per species.
  ///
  /// The halo shows rain, which a station has once however many species
  /// qualify on it. Drawing it per species stacked the same blob several
  /// times in different colours, and since each blob spans ~40km they piled
  /// into a wash with no readable colour. The species are already named by
  /// the marker on top.
  ///
  /// Colour and opacity come from the first qualifying species in JSON
  /// order: the same one the marker stack draws largest and furthest back,
  /// so halo and mushroom agree.
  Widget _buildOverlayLayer() {
    // Ceiling on the layer as a whole, not per halo: they overlap, and four
    // at 0.5 each stack to opaque however low the single one is set.
    return Opacity(
      opacity: AppConstants.cloudLayerOpacity,
      child: _buildClouds(),
    );
  }

  Widget _buildClouds() {
    // In JSON order, so the first species to claim a station keeps it.
    // Archivio's single 'pioggia' layer matches no species and sorts last,
    // which costs nothing: there it is the only layer.
    final ordinate = mushroomSpots.entries.toList()
      ..sort((a, b) {
        int rango(String id) {
          final i = species.indexWhere((s) => s.id == id);
          return i < 0 ? species.length : i;
        }
        return rango(a.key).compareTo(rango(b.key));
      });

    final perStation = <String, MapEntry<String, CloudSpot>>{};
    for (final entry in ordinate) {
      for (final spot in entry.value) {
        perStation.putIfAbsent(
            '${spot.position.latitude},${spot.position.longitude}',
            () => MapEntry(entry.key, spot));
      }
    }

    return OverlayImageLayer(
      overlayImages: [
        for (final entry in perStation.values)
          OverlayImage(
            bounds: LatLngBounds(
              LatLng(
                entry.value.position.latitude - AppConstants.cloudOverlayOffset,
                entry.value.position.longitude - AppConstants.cloudOverlayOffset,
              ),
              LatLng(
                entry.value.position.latitude + AppConstants.cloudOverlayOffset,
                entry.value.position.longitude + AppConstants.cloudOverlayOffset,
              ),
            ),
            opacity: 1.0,
            imageProvider: GradientCloudImage(
              opacity: entry.value.opacity,
              color: _overlayColor(entry.key),
            ),
          ),
      ],
    );
  }

  /// Overlay tint for a species id. Archivio keys its single layer
  /// 'pioggia', which matches no species and falls back to grey.
  Color _overlayColor(String speciesId) {
    for (final s in species) {
      if (s.id == speciesId) return s.color;
    }
    return Colors.grey;
  }

  Widget _buildMarkerLayer() {
    return MarkerLayer(
      markers: markers,
    );
  }
}
