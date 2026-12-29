import '../integrations/mp_facade.dart';
import '../models/emby/emby_playback_info.dart';

/// HTTP headers mpv should send for [url].
///
/// Returns external-CDN headers (provided by [MpFacade]) for known CDN hosts,
/// or `X-Emby-Token` for URLs hosted on the configured Emby/Jellyfin server.
/// `null` when no extra headers are needed.
Map<String, String>? playbackHttpHeaders(
  String url, {
  String? embyServerBase,
  String? embyToken,
}) {
  final extra = MpFacade.instance.extraPlaybackHeaders(url);
  if (extra != null) return extra;

  if (embyServerBase != null &&
      embyToken != null &&
      embyToken.isNotEmpty &&
      isEmbyHostedStreamUrl(url, embyServerBase)) {
    return {'X-Emby-Token': embyToken};
  }

  return null;
}
