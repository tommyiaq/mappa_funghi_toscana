import 'package:flutter/material.dart';

class AppConstants {
  // App configuration
  static const String appTitle = 'Mappa Funghi Toscana';
  static const String userAgentPackageName = 'com.example.mappa_funghi';
  
  // Map configuration
  static const double defaultMapLatitude = 43.47;
  static const double defaultMapLongitude = 11.14;
  static const double defaultMapZoom = 8.0;
  static const String mapTileUrlTemplate = 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
  
  // Species (names, colours, rain thresholds, lag windows, temperature
  // bands) now live in MushroomSpecies and assets/specie.json in the data
  // repo, so they can be changed without an app release.

  // Cloud overlay configuration
  static const double cloudOverlayOffset = 0.2;

  /// Hard ceiling on the rain layer as a whole. Applied once to the composed
  /// layer, not per halo: however many pile up on the same ground, the map
  /// underneath never goes below this much visible.
  static const double cloudLayerOpacity = 0.6;
  
  // Heat shortens the lag between the rain and the flush. At or below
  // tempPivotCelsius the base offsets apply unchanged; every degree of the
  // post-rain mean above it brings the flush one day forward. Evaluated per
  // station, because that mean spans ~11 C across the network (coast to
  // Apennines), and per rain day -- see maxWarmthAccelerationDays.
  // 20, not 18: the post-rain mean across the network runs p25 19.5 /
  // median 21.2 in September, so a pivot of 18 made nearly every station
  // "hot" -- 31% saturated the cap and the median acceleration was 3.2 days,
  // which turned a dynamic window into a near-constant -3/-4. At 20 the
  // median drops to 1.2 days and only 2% reach the cap.
  //
  // Bounded by two field observations: Monticiano La Pineta (porcini found
  // 30/08/2026 from rain 10 days earlier) needs at least 2 days of
  // acceleration, and Barberino on 18/09/2026 must NOT show porcini from
  // rain 9 days earlier, which needs under 3. At 20 they come out 3.8 and
  // 1.5 -- comfortably either side.
  static const double tempPivotCelsius = 20.0;

  // Warmth shortens the lag between rain and flush -- but only warmth that
  // fell AFTER the rain and before the target date can do so. The temperature
  // of days before the rain landed is irrelevant: it cannot accelerate a flush
  // from rain that had not yet fallen. So the acceleration is computed per
  // candidate rain day, over the days between that rain and the target.
  //
  // This also makes the model self-limiting. Rain two days ago has almost no
  // post-rain period, so its acceleration is ~0 and its lag stays at the full
  // 12-17 days, which means it cannot masquerade as today's flush. The earlier
  // per-station shift had no such property: it was driven by the last 12 days
  // regardless of when the rain fell, so the 09/09/2026 downpour showed up as
  // fruiting on 11/09 -- two days later.
  //
  // The cap: no amount of heat makes porcini appear a few days after rain.
  // 4 days keeps porcini at 8-13 instead of the base 12-17, and still
  // reproduces the Monticiano La Pineta find of 30/08/2026 (60.7 mm).
  static const int maxWarmthAccelerationDays = 4;

  // Stations without a thermometer get an interpolated temperature, which
  // carries about a degree of error (RMSE 1.0 C), so they are judged against
  // a band one degree wider. Two degrees, the p95, let through too much.
  static const double estimatedTempMargin = 1.0;
  
  // UI constants
  static const Duration debounceDelay = Duration(milliseconds: 350);
  static const EdgeInsets defaultPadding = EdgeInsets.all(8.0);
  static const EdgeInsets controlPadding = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
  static const double iconSize = 18.0;
  static const double spacingSmall = 4.0;
  static const double spacingMedium = 8.0;
  static const double spacingLarge = 12.0;

  // --- Recruiting people to interview --------------------------------------
  // Play Console only reports aggregates, so it can say how many people use
  // the app often but never which ones. The app therefore asks the heavy
  // users itself, once, and lets them volunteer. Counting happens on the
  // device only -- nothing is transmitted, so "no data collected" stays true.

  /// Where the prompt sends people: a Google Calendar booking page, so they
  /// pick a slot themselves. Far less friction than composing a mail, and it
  /// lands straight in the calendar instead of in an inbox to triage.
  static const String interviewBookingUrl =
      'https://calendar.app.google/RXMZcJLWALEVmqrj6';

  /// A return to the foreground only counts as a new session after this long
  /// away. Without it, switching apps a few times would reach the open count
  /// on its own and the signal would mean nothing.
  static const Duration sessionGap = Duration(minutes: 30);

  /// Steady path: this many consecutive days of use.
  static const int interviewStreakDays = 4;

  /// Intense path: fewer consecutive days, but more sessions inside them.
  /// Fires a day earlier than the steady path for the heaviest users.
  static const int interviewIntenseStreakDays = 3;

  /// Strictly more than this many sessions within the current streak.
  static const int interviewIntenseOpens = 5;
}
