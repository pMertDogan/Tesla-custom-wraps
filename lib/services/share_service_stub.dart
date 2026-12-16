/// Non-web fallback for share links (tests, desktop, mobile builds).
Future<bool> shareWrapLink({
  required String title,
  required String text,
  required String url,
}) async => false;

/// Non-web fallback for copying text.
Future<bool> copyWrapText(String text) async => false;

/// No system share sheet outside the browser build.
bool get supportsNativeShare => false;
