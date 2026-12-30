/// Check pasted text before it reaches the queue, conversation or any model.
/// Keep the server check in telemetry-worker/src/feedback.mjs in sync.
/// These are heuristics for accidental sharing, not a general secret scanner.
final _credential = RegExp(
  r'''(?:^|[^a-z0-9])(?:sk[-_]|xai-|pst-|gsk_|gh[pousr]_|github_pat_|hf_|nvapi-|AIza|AKIA|t(?:xx)?api[-_:]|tx[-_]|nai-(?!diffusion-))[a-z0-9_-]{8,}'''
  r'''|(?:^|[^a-z0-9])eyJ[\w-]{4,}\.[\w-]{4,}\.[\w-]{4,}'''
  r'''|(?:^|[^a-z0-9])(?:bearer|authorization\s*[:=：]\s*basic)\s+[a-z0-9._~+/=-]{4,}'''
  r'''|(?:api[_ -]?key|(?:access|refresh)[_ -]?token|authorization|password|secret|token|密钥|秘钥|令牌|密码|(?:^|[^a-z0-9])key)["'\x60]?\s*[:=：]\s*["'\x60]?[a-z0-9._~+/%=-]{3,}'''
  r'''|(?:api(?:[_ -]?key)?|token|密钥|秘钥|令牌|密码|(?:^|[^a-z0-9])key)(?:\s{1,8}|\s{0,8}(?:是|为|is\b|[:=：])\s{0,8})["'\x60]?[a-z0-9_-]{12,}'''
  r'''|(?:[?&](?:key|api[_-]?key|token|access[_-]?token|auth|signature|secret)=|https?://[^\s/@:]+:[^\s/@]+@)[^\s&]+'''
  r'''|(?:^|[^a-z0-9_-])(?:[a-f0-9]{32,}|(?=[a-z0-9]{0,127}[0-9])[a-z0-9]{24,})'''
  r'''|(?:^|[^a-z0-9_-])[a-z0-9_-]{16,}\s{0,6}(?:这(?:个|串)?|的)?(?:api|key|密钥|秘钥|令牌|填哪|在哪.{0,3}填|怎么填|往哪填)''',
  caseSensitive: false,
);

final _invisible = RegExp(r'[\u200b-\u200f\u2060\ufeff]');

bool containsAssistantCredential(String value, {RegExp? additionalPattern}) {
  final text = value.replaceAll(_invisible, '');
  return _credential.hasMatch(text) ||
      (additionalPattern?.hasMatch(text) ?? false);
}
