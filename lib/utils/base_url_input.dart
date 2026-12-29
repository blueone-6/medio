/// 配置页根地址输入规范化。
///
/// 用户经常直接填写 `192.168.1.10:8096`，或从浏览器地址栏复制
/// `http://host:8096/#/home`。这里统一补全协议、去掉 SPA 片段与末尾斜杠。
library;

final _schemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

/// 输入是否已经带协议（`http://` / `https://` 或任意 `scheme://`）。
bool baseUrlInputHasScheme(String raw) =>
    _schemePattern.hasMatch(raw.trim());

/// 判断主机名是否为局域网或本机回环地址。
bool _isPrivateOrLanHost(String host) {
  final h = host.trim().toLowerCase();
  if (h.isEmpty) return false;
  if (h == 'localhost' || h == '::1' || h == '[::1]' || h.endsWith('.local')) {
    return true;
  }
  if (h.startsWith('127.') ||
      h.startsWith('10.') ||
      h.startsWith('192.168.')) {
    return true;
  }
  if (RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(h)) {
    return true;
  }
  return false;
}

/// 将用户输入的根地址规范化。
///
/// - 未带协议时：若调用方未显式指定 [defaultScheme]，局域网/回环地址默认补 `http`，
///   公网 IP 与公网域名默认补 `https`（防止 Windows 等无系统明文拦截端向公网明文发送凭据）；
/// - 去掉 `#/user` 之类的片段（从浏览器地址栏复制时很常见）；
/// - 去掉末尾多余的 `/`，保留子路径（例如 `host/mp`）。
///
/// 输入为空时返回空串。解析失败时返回补全协议后的原文（去掉末尾斜杠），
/// 让上层仍能给出有意义的错误提示。
String normalizeBaseUrlInput(
  String raw, {
  String? defaultScheme,
}) {
  var text = raw.trim();
  if (text.isEmpty) return '';

  final fragment = text.indexOf('#');
  if (fragment >= 0) text = text.substring(0, fragment).trim();
  if (text.isEmpty) return '';

  String pickScheme(String hostCandidate) {
    if (defaultScheme != null && defaultScheme.isNotEmpty) {
      return defaultScheme;
    }
    return _isPrivateOrLanHost(hostCandidate) ? 'http' : 'https';
  }

  if (text.startsWith('//')) {
    final probe = Uri.tryParse('https:$text');
    final scheme = pickScheme(probe?.host ?? '');
    text = '$scheme:$text';
  } else if (!baseUrlInputHasScheme(text)) {
    final probe = Uri.tryParse('https://$text');
    final scheme = pickScheme(probe?.host ?? '');
    text = '$scheme://$text';
  }

  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty) {
    return text.replaceAll(RegExp(r'/+$'), '');
  }

  return Uri(
    scheme: uri.scheme.toLowerCase(),
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path.replaceAll(RegExp(r'/+$'), ''),
  ).toString();
}
