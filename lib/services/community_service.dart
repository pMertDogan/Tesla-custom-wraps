import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// A wrap someone published to the community gallery.
class CommunityDesign {
  /// Server generated id.
  final String id;

  /// Title the author gave it.
  final String title;

  /// Author handle ("Guest" when left empty).
  final String author;

  /// Vehicle id the wrap is painted for.
  final String vehicleId;

  /// Filter tags.
  final List<String> tags;

  /// Optional prompt or description.
  final String prompt;

  /// When it was published.
  final DateTime createdAt;

  /// Pixel width of the stored PNG.
  final int width;

  /// Pixel height of the stored PNG.
  final int height;

  const CommunityDesign({
    required this.id,
    required this.title,
    required this.author,
    required this.vehicleId,
    required this.tags,
    required this.prompt,
    required this.createdAt,
    this.width = 1024,
    this.height = 1024,
  });

  /// Web path of the artwork.
  String get imagePath => '/api/designs/$id.png';

  /// Absolute artwork URL.
  Uri get imageUri => Uri.base.resolve(imagePath);

  /// Share deep link.
  Uri get shareUri => Uri.parse('${Uri.base.origin}/?share=$id');

  factory CommunityDesign.fromJson(Map<String, dynamic> json) {
    final rawTags = json['tags'];
    final tags = <String>[];
    if (rawTags is List) {
      for (final tag in rawTags) {
        final cleaned = tag.toString().trim();
        if (cleaned.isNotEmpty) tags.add(cleaned);
      }
    }
    return CommunityDesign(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? 'Untitled wrap').toString(),
      author: (json['author'] ?? 'Guest').toString(),
      vehicleId: (json['vehicleId'] ?? '').toString(),
      tags: tags,
      prompt: (json['prompt'] ?? '').toString(),
      createdAt:
          DateTime.tryParse((json['createdAt'] ?? '').toString()) ??
          DateTime.now(),
      width: int.tryParse((json['width'] ?? '').toString()) ?? 1024,
      height: int.tryParse((json['height'] ?? '').toString()) ?? 1024,
    );
  }
}

/// Raised when publishing fails with a human readable message.
class CommunityException implements Exception {
  /// Message shown to the user.
  final String message;
  const CommunityException(this.message);

  @override
  String toString() => 'CommunityException($message)';
}

/// Talks to the small gallery service mounted at `/api`.
class CommunityService {
  const CommunityService._();

  static const Duration _timeout = Duration(seconds: 12);

  /// Lists published designs, newest first. Never throws: an unreachable
  /// gallery leaves the section empty instead of breaking the page.
  static Future<List<CommunityDesign>> list({http.Client? client}) async {
    final own = client == null;
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient
          .get(Uri.base.resolve('/api/designs'))
          .timeout(_timeout);
      if (response.statusCode != 200) return const <CommunityDesign>[];
      final decoded = jsonDecode(response.body);
      final raw = decoded is Map ? decoded['designs'] : decoded;
      if (raw is! List) return const <CommunityDesign>[];
      final result = <CommunityDesign>[];
      for (final item in raw) {
        if (item is Map) {
          final design = CommunityDesign.fromJson(
            item.map((key, value) => MapEntry(key.toString(), value)),
          );
          if (design.id.isNotEmpty) result.add(design);
        }
      }
      return result;
    } on Object {
      return const <CommunityDesign>[];
    } finally {
      if (own) httpClient.close();
    }
  }

  /// Fetches one design's metadata (used by share links).
  static Future<CommunityDesign?> fetch(
    String id, {
    http.Client? client,
  }) async {
    final own = client == null;
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient
          .get(Uri.base.resolve('/api/designs/$id'))
          .timeout(_timeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return null;
      return CommunityDesign.fromJson(
        decoded.map((key, value) => MapEntry(key.toString(), value)),
      );
    } on Object {
      return null;
    } finally {
      if (own) httpClient.close();
    }
  }

  /// Downloads the PNG bytes of [design].
  static Future<Uint8List?> imageBytes(
    CommunityDesign design, {
    http.Client? client,
  }) async {
    final own = client == null;
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient.get(design.imageUri).timeout(_timeout);
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        return null;
      }
      return response.bodyBytes;
    } on Object {
      return null;
    } finally {
      if (own) httpClient.close();
    }
  }

  /// Publishes a wrap to the community gallery.
  static Future<CommunityDesign> publish({
    required String title,
    required String author,
    required String vehicleId,
    required List<String> tags,
    required String prompt,
    required Uint8List image,
    int width = 1024,
    int height = 1024,
    http.Client? client,
  }) async {
    final own = client == null;
    final httpClient = client ?? http.Client();
    try {
      final payload = {
        'title': title.trim(),
        'author': author.trim(),
        'vehicleId': vehicleId,
        'tags': tags,
        'prompt': prompt.trim(),
        'width': width,
        'height': height,
        'image': base64Encode(image),
      };
      final response = await httpClient
          .post(
            Uri.base.resolve('/api/designs'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 200 || response.statusCode == 201) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          return CommunityDesign.fromJson(
            decoded.map((key, value) => MapEntry(key.toString(), value)),
          );
        }
        throw const CommunityException('The gallery sent an odd reply.');
      }
      String message =
          'The gallery refused the upload (${response.statusCode}).';
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['error'] != null) {
          message = decoded['error'].toString();
        }
      } on Object {
        // keep the status message
      }
      throw CommunityException(message);
    } on CommunityException {
      rethrow;
    } on Object {
      throw const CommunityException(
        'Could not reach the gallery. Check your connection and try again.',
      );
    } finally {
      if (own) httpClient.close();
    }
  }
}
