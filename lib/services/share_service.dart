import 'share_service_stub.dart'
    if (dart.library.js_interop) 'share_service_web.dart'
    as impl;

/// Opens the system share sheet when the browser supports it, otherwise
/// copies [url] to the clipboard.
Future<bool> shareWrapLink({
  required String title,
  required String text,
  required String url,
}) => impl.shareWrapLink(title: title, text: text, url: url);

/// Copies [text] to the clipboard.
Future<bool> copyWrapText(String text) => impl.copyWrapText(text);

/// Whether the platform can open a native share sheet.
bool get supportsNativeShare => impl.supportsNativeShare;
