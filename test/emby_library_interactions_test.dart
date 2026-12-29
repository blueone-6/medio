import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/models/emby/emby_media_item.dart';
import 'package:media_client/widgets/library/media_browse_view.dart';

void main() {
  group('EmbyMediaItem M3.2 userData / providerIds / BoxSet parsing', () {
    test('parses IsFavorite, Played, PremiereDate, and ProviderIds', () {
      final item = EmbyMediaItem.fromJson({
        'Id': '101',
        'Name': '星际穿越',
        'Type': 'Movie',
        'PremiereDate': '2014-11-07T00:00:00.0000000Z',
        'ProviderIds': {'Tmdb': '157336', 'Imdb': 'tt0816692'},
        'UserData': {
          'IsFavorite': true,
          'Played': true,
          'PlayedPercentage': 100.0,
        },
      });
      expect(item.userDataIsFavorite, isTrue);
      expect(item.userDataPlayed, isTrue);
      expect(item.premiereDate?.year, 2014);
      expect(item.providerIds?['Tmdb'], '157336');
    });

    test('defaults IsFavorite to false when absent', () {
      final item = EmbyMediaItem.fromJson({
        'Id': '202',
        'Name': '指环王系列',
        'Type': 'BoxSet',
      });
      expect(item.type, 'BoxSet');
      expect(item.userDataIsFavorite, isFalse);
      expect(item.providerIds, isNull);
    });
  });

  group('MediaTypeFilter BoxSet support', () {
    test('maps BoxSet filter label, itemTypes, and collection matching', () {
      expect(MediaTypeFilter.boxSet.label, '合集');
      expect(MediaTypeFilter.boxSet.itemTypes, 'BoxSet');
      expect(MediaTypeFilter.boxSet.matches('boxsets'), isTrue);
      expect(MediaTypeFilter.boxSet.matches('movies'), isFalse);
    });
  });
}
