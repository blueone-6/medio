import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/core/storage/local_storage.dart';
import 'package:media_client/core/theme/app_theme.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/models/emby/emby_session.dart';
import 'package:media_client/services/emby_service.dart';
import 'package:media_client/services/settings_service.dart';
import 'package:media_client/widgets/remote/emby_remote_control_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRemoteEmbyService extends EmbyService {
  _FakeRemoteEmbyService(super.settings, {required this.sessions});

  List<EmbySession> sessions;
  final List<String> calls = [];

  @override
  Future<List<EmbySession>> getControllableSessions() async => sessions;

  @override
  Future<EmbySession?> getSessionById(String sessionId) async {
    for (final s in sessions) {
      if (s.id == sessionId) return s;
    }
    return null;
  }

  @override
  Future<void> castPlayToSession(
    String sessionId, {
    required List<String> itemIds,
    int? startPositionTicks,
    String playCommand = 'PlayNow',
  }) async {
    calls.add('cast:$sessionId:${itemIds.join(",")}:${startPositionTicks ?? 0}');
  }

  @override
  Future<void> sendPlaystateCommand(
    String sessionId,
    String command, {
    int? seekPositionTicks,
  }) async {
    calls.add('playstate:$sessionId:$command:${seekPositionTicks ?? ""}');
  }

  @override
  Future<void> sendGeneralCommand(
    String sessionId,
    String name, {
    Map<String, dynamic>? arguments,
  }) async {
    calls.add('general:$sessionId:$name:${arguments?["Index"] ?? ""}');
  }
}

void main() {
  group('EmbySession fault-tolerant parsing & sorting', () {
    test('parses complete session payload with streams and playState', () {
      final session = EmbySession.fromJson({
        'Id': 'sess-tv-1',
        'DeviceId': 'dev-tv-1',
        'DeviceName': '客厅 Sony Bravia TV',
        'Client': 'Emby for Android TV',
        'UserName': 'alice',
        'SupportsRemoteControl': true,
        'IsActive': true,
        'LastActivityDate': '2026-12-12T10:00:00.000Z',
        'NowPlayingItem': {
          'Id': 'ep-101',
          'Name': '星辰大海',
          'Type': 'Episode',
          'SeriesName': '凡人修仙传',
          'ParentIndexNumber': 1,
          'IndexNumber': 163,
          'RunTimeTicks': 12000000000,
          'MediaStreams': [
            {
              'Index': 1,
              'Type': 'Audio',
              'DisplayTitle': '国语 5.1',
              'Language': 'chi',
              'Codec': 'aac',
            },
            {
              'Index': 2,
              'Type': 'Subtitle',
              'DisplayTitle': '简体中文 ASS',
              'Language': 'chi',
              'Codec': 'ass',
              'IsExternal': true,
            },
          ],
        },
        'PlayState': {
          'PositionTicks': 3000000000,
          'IsPaused': false,
          'IsMuted': false,
          'AudioStreamIndex': 1,
          'SubtitleStreamIndex': 2,
          'CanSeek': true,
        },
      });

      expect(session.id, 'sess-tv-1');
      expect(session.isLikelyTv, isTrue);
      expect(session.isPlaying, isTrue);
      expect(session.nowPlayingItem!.displayTitle, '凡人修仙传 · S01E163');
      expect(session.nowPlayingItem!.episodeSubtitle, '星辰大海');
      expect(session.nowPlayingItem!.audioStreams.length, 1);
      expect(session.nowPlayingItem!.subtitleStreams.length, 1);
      expect(formatEmbyTicks(session.playState!.positionTicks), '05:00');
      expect(formatEmbyTicks(session.nowPlayingItem!.runTimeTicks), '20:00');
    });

    test('handles missing / malformed fields gracefully without throwing', () {
      final session = EmbySession.fromJson({
        'Id': 123,
        'SupportsRemoteControl': 'yes',
        'NowPlayingItem': 'invalid',
        'PlayState': {'PositionTicks': 'bad'},
      });

      expect(session.id, '123');
      expect(session.supportsRemoteControl, isFalse);
      expect(session.nowPlayingItem, isNull);
      expect(session.playState?.positionTicks, isNull);
      expect(formatEmbyTicks(null), '00:00');
      expect(formatEmbyTicks(-1), '00:00');
    });

    test('filterControllableSessions excludes self & non-controllable and prioritizes TV', () {
      final sessions = [
        const EmbySession(
          id: 's-self',
          deviceId: 'my-phone',
          deviceName: 'My Phone',
          client: 'Medio',
          supportsRemoteControl: true,
        ),
        const EmbySession(
          id: 's-no-rc',
          deviceId: 'd-2',
          deviceName: 'iPad',
          client: 'Safari',
          supportsRemoteControl: false,
        ),
        const EmbySession(
          id: 's-web',
          deviceId: 'd-3',
          deviceName: 'Chrome Desktop',
          client: 'Emby Web',
          supportsRemoteControl: true,
          isActive: true,
        ),
        const EmbySession(
          id: 's-tv',
          deviceId: 'd-4',
          deviceName: '客厅电视',
          client: 'Android TV',
          supportsRemoteControl: true,
          isActive: true,
        ),
      ];

      final filtered = filterControllableSessions(
        sessions,
        excludeDeviceId: 'my-phone',
      );
      expect(filtered.map((s) => s.id).toList(), ['s-tv', 's-web']);
    });
  });

  group('EmbyCastAndRemoteSheet widget flow', () {
    late SettingsService settings;

    setUp(() async {
      SharedPreferences.setMockInitialValues({
        StorageKeys.embyServerUrl: 'http://emby.local:8096',
        StorageKeys.embyUserId: 'u1',
        StorageKeys.embyAccessToken: 'tok',
      });
      final prefs = await SharedPreferences.getInstance();
      settings = SettingsService(LocalStorage(prefs));
    });

    testWidgets('casts item to selected TV and invokes remote commands',
        (tester) async {
      const tvSession = EmbySession(
        id: 'sess-tv',
        deviceId: 'dev-tv',
        deviceName: '客厅电视',
        client: 'Emby for Android TV',
        supportsRemoteControl: true,
        isActive: true,
        nowPlayingItem: EmbySessionNowPlaying(
          id: 'm1',
          name: '星际穿越',
          type: 'Movie',
          runTimeTicks: 60000000000,
        ),
        playState: EmbySessionPlayState(
          positionTicks: 10000000000,
          isPaused: false,
        ),
      );
      final fakeEmby = _FakeRemoteEmbyService(settings, sessions: [tvSession]);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
          home: Scaffold(
            body: EmbyCastAndRemoteSheet(
              emby: fakeEmby,
              itemToCast: const EmbyMediaItem(
                id: 'm1',
                name: '星际穿越',
                type: 'Movie',
                userDataPlaybackPositionTicks: 1200000000,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('投播到电视'), findsOneWidget);
      expect(find.text('客厅电视'), findsOneWidget);

      await tester.tap(find.text('客厅电视'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(fakeEmby.calls, contains('cast:sess-tv:m1:1200000000'));

      // Remote view should now be visible
      await tester.pump(const Duration(milliseconds: 1000));
      expect(find.byTooltip('暂停'), findsOneWidget);

      await tester.tap(find.byTooltip('暂停'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(fakeEmby.calls, contains('playstate:sess-tv:PlayPause:'));

      await tester.tap(find.byTooltip('快进 15 秒'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        fakeEmby.calls,
        contains('playstate:sess-tv:Seek:10150000000'),
      );

      // Cleanly unmount so periodic timer stops
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('shows helpful empty state when no TV device is online',
        (tester) async {
      final fakeEmby = _FakeRemoteEmbyService(settings, sessions: const []);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.fromPreset(AppThemePreset.obsidianGold),
          home: Scaffold(
            body: EmbyCastAndRemoteSheet(
              emby: fakeEmby,
              itemToCast: const EmbyMediaItem(
                id: 'm1',
                name: '沙丘 2',
                type: 'Movie',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('暂未发现可投播的电视设备'), findsOneWidget);
      expect(find.text('重新扫描'), findsOneWidget);
    });
  });
}
