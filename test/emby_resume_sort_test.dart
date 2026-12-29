import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/services/emby_service.dart';
import 'package:media_client/services/settings_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

EmbyMediaItem _item(
  String id, {
  String name = '',
  DateTime? lastPlayedDate,
  int? posTicks,
}) {
  return EmbyMediaItem(
    id: id,
    name: name.isEmpty ? 'Item $id' : name,
    type: 'Episode',
    lastPlayedDate: lastPlayedDate,
    userDataPlaybackPositionTicks: posTicks,
  );
}

void main() {
  group('EmbyService resume fields and stable sorting', () {
    test('resumeFields explicitly requests UserDataLastPlayedDate', () {
      final fields = EmbyService.resumeFields
          .split(',')
          .map((e) => e.trim())
          .toSet();
      expect(fields, contains('UserData'));
      expect(fields, contains('UserDataLastPlayedDate'));
    });

    test(
      'preserves server order when all items lack lastPlayedDate (49+ items regression)',
      () {
        // 49 items triggers Dart DualPivotQuicksort (threshold > 32), which
        // previously swapped original index 16 (17th item) to index 0.
        final resumable = [
          for (var i = 1; i <= 23; i++) _item('r$i'),
        ];
        final played = [
          for (var i = 1; i <= 26; i++) _item('p$i'),
        ];

        final merged = mergeAndSortResumeItems(resumable, played);
        expect(merged.length, 49);
        expect(merged.first.id, 'r1');
        expect(merged.take(5).map((e) => e.id).toList(), [
          'r1',
          'r2',
          'r3',
          'r4',
          'r5',
        ]);
        expect(merged[16].id, 'r17');
      },
    );

    test(
      'sorts by lastPlayedDate descending, deduplicates keeping resumable, and preserves order on ties/nulls',
      () {
        final tNewest = DateTime.utc(2026, 12, 28, 11, 0, 43);
        final tMid = DateTime.utc(2026, 12, 27, 10, 52, 41);
        final tSame = DateTime.utc(2026, 12, 26, 15, 27, 4);
        final tOld = DateTime.utc(2026, 8, 16, 8, 55, 13);

        final resumable = [
          _item('dup-newest', lastPlayedDate: tNewest, posTicks: 13000),
          _item('mid', lastPlayedDate: tMid, posTicks: 1400),
          _item('tie-a', lastPlayedDate: tSame),
          _item('nextup-1'),
          _item('nextup-2'),
          _item('old', lastPlayedDate: tOld, posTicks: 427510000),
        ];
        final played = [
          _item('dup-newest', lastPlayedDate: tNewest, posTicks: 0),
          _item('tie-b', lastPlayedDate: tSame),
          _item('played-only', lastPlayedDate: DateTime.utc(2026, 12, 26, 16)),
        ];

        final merged = mergeAndSortResumeItems(resumable, played, limit: 8);
        expect(merged.map((e) => e.id).toList(), [
          'dup-newest',
          'mid',
          'played-only',
          'tie-a',
          'tie-b',
          'old',
          'nextup-1',
          'nextup-2',
        ]);
        expect(merged.first.userDataPlaybackPositionTicks, 13000);
      },
    );

    test(
      'getResume sends UserDataLastPlayedDate to both endpoints and sorts response accurately',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        final previousOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previousOverrides);

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final storage = LocalStorage(prefs);
        final settings = SettingsService(storage);

        final seenFieldParams = <String, String>{};
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));

        server.listen((req) async {
          final path = req.uri.path;
          seenFieldParams[path] = req.uri.queryParameters['Fields'] ?? '';

          Map<String, dynamic> body;
          if (path.endsWith('/Items/Resume')) {
            body = {
              'Items': [
                {
                  'Id': 'ep-old-17',
                  'Name': 'Old Episode',
                  'Type': 'Episode',
                  'UserData': {
                    'LastPlayedDate': '2026-08-16T08:55:13.0000000Z',
                    'PlaybackPositionTicks': 427510000,
                    'Played': true,
                  },
                },
                {
                  'Id': 'ep-newest',
                  'Name': 'Newest Episode',
                  'Type': 'Episode',
                  'UserData': {
                    'LastPlayedDate': '2026-12-28T11:00:43.0000000Z',
                    'PlaybackPositionTicks': 13076440000,
                    'Played': true,
                  },
                },
              ],
            };
          } else {
            body = {
              'Items': [
                {
                  'Id': 'ep-middle',
                  'Name': 'Middle Finished Episode',
                  'Type': 'Episode',
                  'UserData': {
                    'LastPlayedDate': '2026-12-26T15:28:54.0000000Z',
                    'PlaybackPositionTicks': 0,
                    'Played': true,
                  },
                },
              ],
            };
          }

          req.response
            ..statusCode = 200
            ..headers.contentType = ContentType.json
            ..write(jsonEncode(body));
          await req.response.close();
        });

        await settings.setEmbyServerUrl('http://127.0.0.1:${server.port}');
        await settings.setEmbyUserId('user-test-1');
        await settings.setEmbyAccessToken('token-test-1');

        final emby = EmbyService(settings);
        addTearDown(() => emby.close(force: true));

        final items = await emby.getResume(limit: 30);

        expect(
          seenFieldParams['/emby/Users/user-test-1/Items/Resume'],
          contains('UserDataLastPlayedDate'),
        );
        expect(
          seenFieldParams['/emby/Users/user-test-1/Items'],
          contains('UserDataLastPlayedDate'),
        );
        expect(items.map((e) => e.id).toList(), [
          'ep-newest',
          'ep-middle',
          'ep-old-17',
        ]);
      },
    );
  });
}
