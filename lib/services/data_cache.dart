import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// On-disk cache for the files the app pulls from the data repo.
///
/// Every launch used to re-download ~230 KB (two CSVs, the species file, the
/// marker icons) before the map could draw anything. The bytes matter less
/// than the round trips: in a valley with one bar that is seconds of empty
/// map, exactly where the app is used.
///
/// The rules:
///  * within [freshFor] the cached copy is used with NO network call at all;
///  * after that a conditional request is made, which GitHub answers with
///    304 and zero bytes when nothing changed (verified against
///    raw.githubusercontent.com);
///  * if the network fails the cached copy is used whatever its age, so the
///    app keeps working offline.
///
/// Revalidation is awaited rather than applied in the background: the data
/// changes once a day and a mushroom forecast showing yesterday's rain would
/// be worse than one extra fast request.
class DataCache {
  /// How long a cached copy is trusted without asking the server. Long enough
  /// to make repeated openings during a trip free, short enough that the
  /// daily update is picked up the first time the app is opened after it.
  static const Duration freshFor = Duration(hours: 1);

  static const Duration _timeout = Duration(seconds: 10);

  /// Swappable so the caching rules can be tested without a network or a
  /// platform channel.
  @visibleForTesting
  static http.Client client = http.Client();

  /// Set in tests to a temporary directory.
  @visibleForTesting
  static Directory? directoryOverride;

  static Directory? _dir;

  static Future<Directory> _cacheDir() async {
    final override = directoryOverride;
    if (override != null) {
      if (!await override.exists()) await override.create(recursive: true);
      return override;
    }
    final existing = _dir;
    if (existing != null) return existing;
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/data_cache');
    if (!await dir.exists()) await dir.create(recursive: true);
    return _dir = dir;
  }

  static String _key(String url) =>
      sha256.convert(utf8.encode(url)).toString().substring(0, 32);

  static Future<File> _fileFor(String url) async =>
      File('${(await _cacheDir()).path}/${_key(url)}');

  /// Fetches [url], using the cache when it can.
  ///
  /// Returns null only when there is neither a usable response nor anything
  /// cached -- callers treat that as "fall back to what shipped".
  static Future<Uint8List?> fetch(String url) async {
    // The web build has no application directory and the browser already
    // caches; going through the file system there would only add failures.
    if (kIsWeb) return _networkOnly(url);

    File? file;
    try {
      file = await _fileFor(url);
    } catch (_) {
      return _networkOnly(url);
    }

    final prefs = await SharedPreferences.getInstance();
    final etagKey = 'cache_etag_${_key(url)}';
    final timeKey = 'cache_time_${_key(url)}';

    Uint8List? cached;
    if (await file.exists()) {
      try {
        cached = await file.readAsBytes();
      } catch (_) {
        cached = null;
      }
    }

    if (cached != null) {
      final fetchedAt = prefs.getInt(timeKey);
      if (fetchedAt != null) {
        final age = DateTime.now().millisecondsSinceEpoch - fetchedAt;
        if (age >= 0 && age < freshFor.inMilliseconds) return cached;
      }
    }

    try {
      final etag = cached == null ? null : prefs.getString(etagKey);
      final response = await client.get(
        Uri.parse(url),
        headers: {if (etag != null) 'If-None-Match': etag},
      ).timeout(_timeout);

      if (response.statusCode == 304 && cached != null) {
        await prefs.setInt(timeKey, DateTime.now().millisecondsSinceEpoch);
        return cached;
      }
      if (response.statusCode == 200) {
        final bytes = response.bodyBytes;
        try {
          // Write then rename, never in place: a process killed mid-write
          // would otherwise leave a truncated CSV that still parses, and the
          // map would quietly show fewer stations. Rename is atomic, so the
          // cache file is either the old copy or the whole new one.
          final tmp = File('${file.path}.tmp');
          await tmp.writeAsBytes(bytes, flush: true);
          await tmp.rename(file.path);
          await prefs.setInt(timeKey, DateTime.now().millisecondsSinceEpoch);
          final newEtag = response.headers['etag'];
          if (newEtag != null) {
            await prefs.setString(etagKey, newEtag);
          } else {
            await prefs.remove(etagKey);
          }
        } catch (_) {
          // Writing failed (no space, no permission): still serve the bytes.
        }
        return bytes;
      }
    } catch (_) {
      // Offline, DNS failure, timeout: fall through to whatever we hold.
    }

    return cached;
  }

  /// Same contract as [fetch], decoded as UTF-8 text.
  static Future<String?> fetchText(String url) async {
    final bytes = await fetch(url);
    if (bytes == null) return null;
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return utf8.decode(bytes, allowMalformed: true);
    }
  }

  static Future<Uint8List?> _networkOnly(String url) async {
    try {
      final response = await client.get(Uri.parse(url)).timeout(_timeout);
      return response.statusCode == 200 ? response.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }

  /// Tests and diagnostics.
  static Future<void> clear() async {
    if (kIsWeb) return;
    try {
      final dir = await _cacheDir();
      if (await dir.exists()) await dir.delete(recursive: true);
      if (directoryOverride == null) _dir = null;
    } catch (_) {}
  }
}
