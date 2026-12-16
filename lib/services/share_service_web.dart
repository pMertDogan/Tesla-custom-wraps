import 'dart:js_interop';
import 'dart:js_interop_unsafe';

@JS('navigator')
external JSObject get _navigator;

@JS('navigator.share')
external JSPromise<JSAny?> _navigatorShare(JSObject data);

@JS('navigator.clipboard.writeText')
external JSPromise<JSAny?> _writeText(JSString text);

/// Whether the browser exposes `navigator.share`.
bool get supportsNativeShare {
  try {
    return _navigator.has('share');
  } on Object {
    return false;
  }
}

/// Shares [url] through the native share sheet when available, else copies
/// it to the clipboard.
Future<bool> shareWrapLink({
  required String title,
  required String text,
  required String url,
}) async {
  if (supportsNativeShare) {
    try {
      final data =
          <String, Object?>{'title': title, 'text': text, 'url': url}.jsify()
              as JSObject;
      await _navigatorShare(data).toDart;
      return true;
    } on Object {
      // The user may have cancelled, or the data was rejected; try copying.
    }
  }
  return copyWrapText(url);
}

/// Copies [text] to the clipboard.
Future<bool> copyWrapText(String text) async {
  try {
    await _writeText(text.toJS).toDart;
    return true;
  } on Object {
    return false;
  }
}
