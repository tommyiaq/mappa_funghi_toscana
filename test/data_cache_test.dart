import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mappa_funghi_toscana/services/data_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _url = 'https://example.com/assets/pluvio_completi.csv';

/// Records what the app actually asked the network for.
class _Server {
  int calls = 0;
  int conditionalCalls = 0;
  String body;
  String etag;

  /// When true, answers a matching If-None-Match with 304 and no body, as
  /// raw.githubusercontent.com does.
  bool supports304 = true;

  _Server({this.body = 'v1'}) : etag = '"aaa"';

  http.Client get client => MockClient((request) async {
        calls++;
        final sent = request.headers['If-None-Match'];
        if (sent != null) {
          conditionalCalls++;
          if (supports304 && sent == etag) {
            return http.Response('', 304);
          }
        }
        return http.Response(body, 200, headers: {'etag': etag});
      });
}

class _OfflineServer {
  int calls = 0;
  http.Client get client => MockClient((_) async {
        calls++;
        throw const SocketException('offline');
      });
}

void main() {
  late Directory temp;

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('cache_test');
    DataCache.directoryOverride = temp;
  });

  tearDown(() async {
    DataCache.directoryOverride = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  group('first run', () {
    test('downloads and returns the body', () async {
      final server = _Server(body: 'pioggia');
      DataCache.client = server.client;
      expect(await DataCache.fetchText(_url), 'pioggia');
      expect(server.calls, 1);
    });
  });

  group('within the freshness window', () {
    test('a second read touches the network ZERO times', () async {
      final server = _Server(body: 'pioggia');
      DataCache.client = server.client;

      await DataCache.fetchText(_url);
      expect(server.calls, 1);

      // This is the whole point: reopening the app must cost nothing.
      expect(await DataCache.fetchText(_url), 'pioggia');
      expect(server.calls, 1, reason: 'no request should have been made');
    });

    test('it serves the cached bytes, not a stale in-memory copy', () async {
      final server = _Server(body: 'pioggia');
      DataCache.client = server.client;
      await DataCache.fetchText(_url);

      // Server moves on, but we are still inside the window.
      server.body = 'nuovo';
      server.etag = '"bbb"';
      expect(await DataCache.fetchText(_url), 'pioggia');
    });
  });

  group('once the cached copy is stale', () {
    /// Ages the stored timestamp past the freshness window.
    Future<void> expire() async {
      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        if (key.startsWith('cache_time_')) {
          await prefs.setInt(
              key,
              DateTime.now()
                  .subtract(DataCache.freshFor * 2)
                  .millisecondsSinceEpoch);
        }
      }
    }

    test('asks conditionally and keeps the cache on 304', () async {
      final server = _Server(body: 'pioggia');
      DataCache.client = server.client;
      await DataCache.fetchText(_url);
      await expire();

      expect(await DataCache.fetchText(_url), 'pioggia');
      expect(server.conditionalCalls, 1,
          reason: 'the stored ETag must be sent');
    });

    test('takes the new body when the file really changed', () async {
      final server = _Server(body: 'pioggia');
      DataCache.client = server.client;
      await DataCache.fetchText(_url);
      await expire();

      server.body = 'nuovo';
      server.etag = '"bbb"';
      expect(await DataCache.fetchText(_url), 'nuovo');

      // And the new copy is what is served next time, without asking again.
      expect(await DataCache.fetchText(_url), 'nuovo');
    });

    test('a server that ignores If-None-Match still works', () async {
      final server = _Server(body: 'pioggia')..supports304 = false;
      DataCache.client = server.client;
      await DataCache.fetchText(_url);
      await expire();
      expect(await DataCache.fetchText(_url), 'pioggia');
    });
  });

  group('offline', () {
    test('serves the cache however old it is', () async {
      final server = _Server(body: 'pioggia');
      DataCache.client = server.client;
      await DataCache.fetchText(_url);

      final prefs = await SharedPreferences.getInstance();
      for (final key in prefs.getKeys()) {
        if (key.startsWith('cache_time_')) {
          await prefs.setInt(key, 0); // ancient
        }
      }

      final offline = _OfflineServer();
      DataCache.client = offline.client;
      expect(await DataCache.fetchText(_url), 'pioggia',
          reason: 'the map must still open in the woods with no signal');
      expect(offline.calls, 1);
    });

    test('returns null when there is nothing cached either', () async {
      DataCache.client = _OfflineServer().client;
      expect(await DataCache.fetchText(_url), isNull);
    });
  });

  group('when the file system is unavailable', () {
    // This is the floor under the whole feature: if path_provider is missing
    // or the directory cannot be made, the cache must disappear silently and
    // leave exactly the app we have today -- fetching over the network every
    // time -- rather than breaking the map.
    test('falls back to plain network fetching', () async {
      // A directory that cannot be created: a FILE sits where it should go.
      final blocker = File('${temp.path}/blocked');
      await blocker.writeAsString('not a directory');
      DataCache.directoryOverride = Directory('${blocker.path}/sub');

      final server = _Server(body: 'pioggia');
      DataCache.client = server.client;

      expect(await DataCache.fetchText(_url), 'pioggia');
      expect(await DataCache.fetchText(_url), 'pioggia');
      // No caching is possible, so every read goes to the network -- which is
      // precisely today's behaviour, not a failure.
      expect(server.calls, 2);
    });

    test('still returns null offline, without throwing', () async {
      final blocker = File('${temp.path}/blocked2');
      await blocker.writeAsString('not a directory');
      DataCache.directoryOverride = Directory('${blocker.path}/sub');
      DataCache.client = _OfflineServer().client;
      expect(await DataCache.fetchText(_url), isNull);
    });
  });

  group('two files do not collide', () {
    test('each url keeps its own cached copy', () async {
      const other = 'https://example.com/assets/temp_completi.csv';
      DataCache.client = MockClient((request) async => http.Response(
          request.url.path.contains('temp') ? 'temperature' : 'pioggia', 200,
          headers: {'etag': '"x"'}));

      expect(await DataCache.fetchText(_url), 'pioggia');
      expect(await DataCache.fetchText(other), 'temperature');
      expect(await DataCache.fetchText(_url), 'pioggia');
    });
  });

  group('binary content', () {
    test('icons survive the round trip byte for byte', () async {
      final png = utf8.encode('\x89PNG\r\n\x1a\nfake');
      DataCache.client = MockClient((_) async =>
          http.Response.bytes(png, 200, headers: {'etag': '"p"'}));
      final first = await DataCache.fetch('https://example.com/icona.png');
      expect(first, equals(png));
      final second = await DataCache.fetch('https://example.com/icona.png');
      expect(second, equals(png));
    });
  });
}
