import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/integrations/mp_facade_community.dart';

void main() {
  group('CommunityMpFacade 115 CDN headers', () {
    const facade = CommunityMpFacade();
    const cdnUrl = 'https://cdnfhnfile.115cdn.net/video.mp4?t=9999999999&k=abc';

    test('recognizes 115 CDN direct playback urls', () {
      expect(facade.isExternalCdnUrl(cdnUrl), isTrue);
    });

    test('injects 115 headers for direct CDN playback', () {
      final headers = facade.extraPlaybackHeaders(cdnUrl);

      expect(headers, isNotNull);
      expect(headers!['Referer'], 'https://115.com/');
      expect(headers['Origin'], 'https://115.com/');
      expect(headers['User-Agent'], isNotEmpty);
    });

    test('injects 115 headers for Emby strm redirect fallback', () {
      final headers = facade.strmRedirectPlaybackHeaders();

      expect(headers, isNotNull);
      expect(headers!['Referer'], 'https://115.com/');
      expect(headers['Origin'], 'https://115.com/');
      expect(headers['User-Agent'], isNotEmpty);
    });
  });
}
