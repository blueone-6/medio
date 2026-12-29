import 'package:flutter_test/flutter_test.dart';
import 'package:media_client/models/emby/emby_device_profile.dart';

void main() {
  test('android profile declares full direct-play codecs and disables transcoding', () {
    final profile = buildEmbyDeviceProfile(android: true);
    final directProfiles = profile['DirectPlayProfiles'] as List<dynamic>;

    final videoProfile = directProfiles.firstWhere(
      (p) => (p as Map)['Type'] == 'Video',
    ) as Map;

    final audioCodec = videoProfile['AudioCodec'] as String;
    expect(audioCodec.toLowerCase(), contains('truehd'));
    expect(audioCodec.toLowerCase(), contains('mlp'));
    expect(profile['TranscodingProfiles'], isEmpty);
  });

  test('desktop profile keeps TrueHD for mpv direct play', () {
    final profile = buildEmbyDeviceProfile(android: false);
    final directProfiles = profile['DirectPlayProfiles'] as List<dynamic>;

    final videoProfile = directProfiles.firstWhere(
      (p) => (p as Map)['Type'] == 'Video',
    ) as Map;

    final audioCodec = videoProfile['AudioCodec'] as String;
    expect(audioCodec.toLowerCase(), contains('truehd'));
  });
}
