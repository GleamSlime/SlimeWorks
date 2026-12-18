/// 反馈中心与系统通知共用的敏感文本脱敏规则。
///
/// 系统通知可能出现在锁屏/通知中心，任何展示文本都不得带出地址、绝对路径、
/// 令牌、授权码或邮箱；规则收敛在这里，避免两套展示链路各维护一份黑白名单。
const String credentialKeyPattern =
    r'(?:access[_-]?token|auth[_-]?code|client[_-]?secret|api[_-]?key|'
    r'token|authorization|password|passwd|secret|'
    r'密码|口令|令牌|授权码|密钥)';

final RegExp _urlPattern = RegExp(r'https?://[^\s]+');
final RegExp _pathPattern = RegExp(
  r'(?:/Users/|/Volumes/|/private/var/|/var/folders/|[A-Za-z]:\\)[^\s]+',
);
final RegExp _authorizationPattern = RegExp(
  r'\b(authorization)\s*[=:]\s*[^\r\n,;；]+',
  caseSensitive: false,
);
final RegExp _bearerPattern = RegExp(
  r'\bBearer\s+[A-Za-z0-9._~+/=-]+',
  caseSensitive: false,
);
final RegExp _credentialPattern = RegExp(
  '($credentialKeyPattern)\\s*[=:：]\\s*[^\\s,;；]+',
  caseSensitive: false,
);
final RegExp _emailPattern = RegExp(
  r'\b[0-9A-Za-z._%+-]+@[0-9A-Za-z.-]+\.[A-Za-z]{2,}\b',
);
final RegExp _authCodePattern = RegExp(
  r'\b[0-9A-Fa-f]{4}(?:-[0-9A-Fa-f]{4}){3}\b',
);

bool containsSensitiveText(String value) {
  return _urlPattern.hasMatch(value) ||
      _pathPattern.hasMatch(value) ||
      _bearerPattern.hasMatch(value) ||
      _emailPattern.hasMatch(value) ||
      _authCodePattern.hasMatch(value) ||
      RegExp(
        '$credentialKeyPattern\\s*[=:：]',
        caseSensitive: false,
      ).hasMatch(value);
}

String sanitizeSensitiveText(String value, {int maxLength = 500}) {
  var safe = value
      // 整条 URL 替换，查询参数中的令牌不会单独残留。
      .replaceAll(_urlPattern, '[地址已隐藏]')
      .replaceAll(_pathPattern, '[路径已隐藏]')
      .replaceAllMapped(
        // Authorization 后面的整段凭据都要隐藏，不能只遮住 Bearer/Basic。
        _authorizationPattern,
        (match) => '${match[1]}=***',
      )
      .replaceAll(_bearerPattern, 'Bearer ***')
      .replaceAllMapped(
        _credentialPattern,
        (match) => '${match[1]}=***',
      )
      .replaceAll(_emailPattern, '[邮箱已隐藏]')
      .replaceAll(_authCodePattern, '[凭据已隐藏]');
  if (maxLength > 0 && safe.length > maxLength) {
    safe = '${safe.substring(0, maxLength - 3)}…';
  }
  return safe;
}
