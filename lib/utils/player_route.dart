import '../models/emby/emby_media_item.dart';
import '../core/logging/app_log.dart';

/// Resume hint carried by the `/player` route (`positionTicks`).
///
/// This must be **exactly** the value [playerRouteForItem] puts in the route:
/// playback prewarm keys its cache on `(itemId, ticks)` and the player screen
/// looks the entry up with the route's `positionTicks`. When the two disagree
/// the warm is silently never used and the player pays a cold `PlaybackInfo`
/// (seconds on a strm server), which is what happened while this helper gated
/// on the played percentage but the route only gated on the ticks.
///
/// Emby reports a position with `PlayedPercentage = 0` (or none) often enough
/// that the ticks alone must decide.
int playerStartTimeTicks(EmbyMediaItem? item) {
  if (item == null) return 0;
  final ticks = item.userDataPlaybackPositionTicks;
  return (ticks != null && ticks > 0) ? ticks : 0;
}

/// Builds `/player` route with list/detail resume hints when available.
String playerRouteForItem(String itemId, {EmbyMediaItem? item}) {
  final params = <String, String>{'itemId': itemId};
  if (item != null) {
    final pct = item.userDataPlayedPercentage;
    if (pct != null && pct > 0 && pct < 99.5) {
      params['playedPercentage'] = pct.toString();
    }
    final ticks = playerStartTimeTicks(item);
    if (ticks > 0) {
      params['positionTicks'] = '$ticks';
    }
    AppLog.instance.i('PlayerRoute', 'itemId=$itemId item=${item.name} '
        'playedPct=$pct positionTicks=$ticks');
  } else {
    AppLog.instance.i('PlayerRoute', 'itemId=$itemId item=NULL (no resume hint)');
  }
  return Uri(path: '/player', queryParameters: params).toString();
}
