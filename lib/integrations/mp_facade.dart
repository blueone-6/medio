import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../services/emby_service.dart';
import '../services/settings_service.dart';
import 'mp_facade_community.dart';
import 'mp_login_result.dart';

export 'mp_login_result.dart';

/// Metadata for an extra navigation entry contributed by an optional facade.
class MpSidebarEntry {
  const MpSidebarEntry({
    required this.icon,
    required this.label,
    required this.route,
  });

  final IconData icon;
  final String label;
  final String route;
}

/// Optional integration seam. Medio Community binds [CommunityMpFacade].
abstract interface class MpFacade {
  static const MpFacade instance = CommunityMpFacade();

  /// True only in the full build.
  bool get moviePilotEnabled;

  /// Subtitle for settings rows: `"Emby / MoviePilot"` vs `"Emby"`.
  String get appSubtitle;

  // ── Playback ────────────────────────────────────────────────────────────

  /// Whether [url] is an external CDN (signed URL, custom Referer required).
  bool isExternalCdnUrl(String url);

  /// Whether an Emby `MediaSources[].Path` value points at a server-side
  /// redirect plugin (e.g. P115StrmHelper) that the desktop client must open
  /// via the Emby `/stream` proxy rather than directly.
  bool isStrmRedirectPath(String embyPath);

  /// Extra HTTP headers for [url] (Referer/Origin/UA for external CDNs).
  /// Returns `null` when no extras are needed.
  Map<String, String>? extraPlaybackHeaders(String url);

  /// Headers required when opening an Emby `/stream` URL that represents a
  /// server-side strm redirect target. Full builds may need to send the same
  /// CDN Referer/UA on the initial `/stream` request so mpv's followed 307 uses
  /// the expected hotlink context; community builds return `null`.
  Map<String, String>? strmRedirectPlaybackHeaders();

  /// Resolves the Emby `/stream` URL for a server-side redirect target into a
  /// fresh direct CDN URL, or returns `null` to keep the Emby URL (mpv will
  /// follow the 307 itself).
  Future<String?> resolveStrmCdnOpenUrl({
    required String embyStreamUrl,
    Future<String>? cdnUrlFuture,
    required EmbyService emby,
    required SettingsService settings,
    required bool Function() isCancelled,
    String logTag = 'Player',
  });

  /// Asks the integration to invalidate any server-side strm redirect cache so
  /// the next resolve attempt can return a fresh signed URL. No-op in
  /// community builds.
  Future<bool> clearStrmRedirectCache(SettingsService settings);

  /// Pre-resolves the Emby `/stream` redirect chain so the player can open the
  /// final CDN URL directly. Returns `null` when the integration declines.
  Future<String>? prefetchStrmCdnUrl({
    required String embyStreamUrl,
    required EmbyService emby,
  });

  // ── Account login ───────────────────────────────────────────────────────

  /// Logs in to MoviePilot with a username/password (plus optional OTP) and
  /// persists the resulting short-lived access token in [settings].
  ///
  /// The static API token remains untouched: it is still used by plugin
  /// endpoints and image proxies that only accept `?token=`.
  /// Community builds return an unsupported result.
  Future<MpLoginResult> loginMoviePilot({
    required SettingsService settings,
    required String baseUrl,
    required String username,
    required String password,
    String? otpPassword,
    bool rememberPassword = true,
  });

  // ── URL rewriting ───────────────────────────────────────────────────────

  /// Rewrites docker-internal hostnames in [url] using user-configured public
  /// bases. Returns [url] unchanged when no rewrite applies.
  String rewriteDockerHost(String url, SettingsService settings);

  // ── Routing / UI ────────────────────────────────────────────────────────

  /// Extra `GoRoute`s to append to the main router (Discover / Subscriptions).
  List<RouteBase> buildExtraRoutes();

  /// Extra sidebar entries for the desktop home shell.
  List<MpSidebarEntry> buildExtraSidebarEntries();

  /// Optional companion server configuration card shown on mobile/desktop.
  Widget? buildServerConfigCard(BuildContext context);

  /// Optional 10ft TV companion login view shown on the TV server config screen.
  Widget? buildTvServerConfigView(
    BuildContext context, {
    required VoidCallback onSwitchToEmbyDirect,
  });

  /// Embedded Discover pane for the home shell. `null` in community.
  /// [maxContentWidth] restricts the content width on desktop;
  /// [searchExpanded] toggles the mobile search bar from the shell header.
  Widget? buildDiscoverPane({
    double? maxContentWidth,
    ValueNotifier<bool>? searchExpanded,
  });

  /// Embedded Subscriptions pane for the desktop home shell. `null` in community.
  /// [maxContentWidth] restricts the category bar and list area; the search bar
  /// width is constrained by [HomeLayout] to match the home / movies / series layout.
  Widget? buildSubscriptionsPane({double? maxContentWidth});

  /// Embedded MoviePilot notification-center pane for the desktop home shell.
  /// `null` in community.
  Widget? buildNotificationsPane({double? maxContentWidth});

  /// Compact unread-count badge for sidebar / drawer entries. Returns `null`
  /// in community or when there is nothing to show.
  Widget? buildNotificationBadge();

  /// AppBar / TV notification entry (icon + badge). `null` in community.
  Widget? buildNotificationButton(BuildContext context);

  /// 媒体库浏览到底 / 空态时的订阅入口。社区版没有订阅能力，返回 `null`；
  /// 全功能版负责文案与导航，共享代码里不出现 full-only 路由字符串。
  Widget? buildLibrarySubscribeCta(BuildContext context);

  /// 设置页「服务端状态与体检」入口（桌面 / 手机）。社区版返回 `null`。
  Widget? buildServerStatusSettingsTile(BuildContext context);

  /// 设置页「服务端状态与体检」入口（TV 端焦点行）。社区版返回 `null`。
  Widget? buildTvServerStatusSettingsTile(
    BuildContext context, {
    required double traversalOrder,
  });

  /// TV 端「发现」大屏货架页。社区版返回 `null`。
  Widget? buildTvDiscoverPane();

  /// TV 端「订阅」大屏管理页。社区版返回 `null`。
  Widget? buildTvSubscriptionsPane();

  // ── Family Hub RBAC & Multi-Domain (Photos / Music reservation) ─────────

  bool canAccessDiscover(SettingsService settings);
  bool canAccessSubscriptions(SettingsService settings);
  bool canAccessServerAdmin(SettingsService settings);
  bool canAccessPhotos(SettingsService settings);
  bool canAccessMusic(SettingsService settings);

  /// Compact active family member chip for sidebars/drawers. `null` in community.
  Widget? buildFamilyMemberHeaderChip(
    BuildContext context, {
    bool compact = false,
  });

  /// Embedded Photos pane for mobile / desktop home shell. `null` in community.
  Widget? buildPhotosPane({double? maxContentWidth});

  /// Compact icon action widget(s) for the mobile Photos page header (search +
  /// upload / backup trigger with live upload progress ring). `null` in community.
  Widget? buildPhotosHeaderAction(BuildContext context);

  /// Called when the user switches to the Photos tab in the mobile shell so
  /// any uninitialized or previously errored photo timeline loads immediately.
  void onPhotosTabSelected(WidgetRef ref);

  /// Embedded Photos pane for TV home shell. `null` in community.
  Widget? buildTvPhotosPane();

  /// Settings tile: switch active family member. `null` in community.
  Widget? buildFamilySwitchSettingsTile(
    BuildContext context,
    SettingsService settings,
  );

  /// Settings tile (admin-only): manage family members & permissions.
  Widget? buildFamilyMembersSettingsTile(
    BuildContext context,
    SettingsService settings,
  );

  /// TV settings tile: switch active family member.
  Widget? buildTvFamilySwitchSettingsTile(
    BuildContext context,
    SettingsService settings, {
    required double traversalOrder,
  });

  /// TV settings tile (admin-only): manage family members.
  Widget? buildTvFamilyMembersSettingsTile(
    BuildContext context,
    SettingsService settings, {
    required double traversalOrder,
  });

  /// Lifecycle hook invoked on app launch and foreground resume (e.g. mobile
  /// incremental photo auto-backup, foreground notification polling). No-op in
  /// community builds.
  void onAppForegrounded(WidgetRef ref);

  /// Lifecycle hook invoked when the app leaves the foreground (e.g. pausing
  /// foreground notification polling). No-op in community builds.
  void onAppBackgrounded(WidgetRef ref);

  /// Called when Emby returns HTTP 401 for an authenticated request, allowing
  /// full builds to immediately verify/refresh the bound Family Hub session
  /// instead of waiting for the next foreground poll. No-op in community.
  void onEmbyUnauthorized(Ref ref);

  /// Refreshes notifications in the foreground (e.g. when the user manually
  /// refreshes the media library). No-op in community builds.
  void refreshNotifications(WidgetRef ref, {bool force = false});

  /// Wraps the root router child with the in-app foreground notification
  /// banner host. Returns [child] unchanged in community builds.
  Widget wrapNotificationOverlay(
    BuildContext context,
    Widget child,
    GoRouter router,
  );
}
