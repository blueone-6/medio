/// 用户输入是否已包含 http/https 协议。
bool embyServerUrlHasScheme(String raw) {
  final lower = raw.trim().toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}

/// 将用户输入规范化为可尝试的服务器根 URL 列表。
///
/// 未带协议时：
/// - 局域网 / 回环地址（RFC1918、`127.*`、`localhost`、`.local`）先尝试 `https://` 再回退 `http://`；
/// - 公网 IP 或公网域名仅尝试 `https://`，防止在公网静默降级为明文 HTTP 泄露账号密码。
/// 已带协议时只返回一个候选地址。
List<String> embyServerUrlCandidates(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return [];

  if (embyServerUrlHasScheme(trimmed)) {
    final normalized = _normalizeWithScheme(trimmed);
    return normalized == null ? [] : [normalized];
  }

  final hostPart = trimmed.replaceAll(RegExp(r'/+$'), '');
  final httpsCandidate = 'https://$hostPart';
  if (_isPrivateOrLanHost(httpsCandidate)) {
    return [
      httpsCandidate,
      'http://$hostPart',
    ];
  }
  return [httpsCandidate];
}

bool _isPrivateOrLanHost(String httpsUrl) {
  final host = (Uri.tryParse(httpsUrl)?.host ?? '').trim().toLowerCase();
  if (host.isEmpty) return false;
  if (host == 'localhost' || host == '::1' || host.endsWith('.local')) {
    return true;
  }
  if (host.startsWith('127.') ||
      host.startsWith('10.') ||
      host.startsWith('192.168.')) {
    return true;
  }
  if (RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(host)) {
    return true;
  }
  return false;
}

String? _normalizeWithScheme(String raw) {
  final uri = Uri.tryParse(raw);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
  final portPart = uri.hasPort ? ':${uri.port}' : '';
  final path = uri.path == '/' ? '' : uri.path.replaceAll(RegExp(r'/+$'), '');
  return '${uri.scheme}://${uri.host}$portPart$path';
}

/// 由服务器根 URL 构造 Emby API 根路径 `{server}/emby`。
/// 若输入本身已以 `/emby` 结尾，则不重复拼接。
String embyApiRootForServerUrl(String base) {
  final trimmed = base.trim();
  final withoutTrailing = trimmed.endsWith('/')
      ? trimmed.substring(0, trimmed.length - 1)
      : trimmed;
  final uri = Uri.parse(withoutTrailing);
  final port = uri.hasPort ? ':${uri.port}' : '';
  final path = uri.path.replaceAll(RegExp(r'/+$'), '');
  if (path.toLowerCase().endsWith('/emby')) {
    return '${uri.scheme}://${uri.host}$port$path';
  }
  return '${uri.scheme}://${uri.host}$port$path/emby';
}
