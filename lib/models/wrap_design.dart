import 'dart:typed_data';

/// A wrap design produced by the AI, picked from the gallery or published by
/// the community, kept in memory for the session.
class WrapDesign {
  /// Unique id of the design.
  final String id;

  /// Id of the [TeslaModel] the design was generated for.
  final String modelId;

  /// The user prompt that produced this design, or the preset name.
  final String prompt;

  /// Display title of the design, when it has one (presets and community
  /// designs do; fresh AI output uses the prompt).
  final String? title;

  /// Free-form tags for filtering in the gallery, e.g. `football`, `istanbul`.
  final List<String> tags;

  /// Name of the person who shared the design, for community entries.
  final String? author;

  /// Encoded image bytes (PNG or JPEG depending on the provider).
  final Uint8List bytes;

  /// MIME type of [bytes].
  final String mimeType;

  /// Id of the provider that generated the design.
  final String providerId;

  /// When the design was generated.
  final DateTime createdAt;

  const WrapDesign({
    required this.id,
    required this.modelId,
    required this.prompt,
    required this.bytes,
    required this.mimeType,
    required this.providerId,
    required this.createdAt,
    this.title,
    this.tags = const <String>[],
    this.author,
  });

  /// Name shown on cards and in toasts.
  String get displayName {
    final explicit = title?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    final fromPrompt = prompt.trim();
    return fromPrompt.isEmpty ? 'Untitled wrap' : fromPrompt;
  }

  @override
  String toString() => 'WrapDesign($id, model: $modelId)';
}
