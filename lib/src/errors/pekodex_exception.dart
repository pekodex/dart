/// Base exception for all Pekodex runtime and manifest errors.
sealed class PekodexException implements Exception {
  const PekodexException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() =>
      '$runtimeType: $message${cause != null ? ' ($cause)' : ''}';
}

/// Thrown when a source JSON manifest is malformed, invalid, or missing required fields.
final class PekodexManifestException extends PekodexException {
  const PekodexManifestException(super.message, {this.sourceId, super.cause});

  final String? sourceId;
}

/// Thrown when an HTTP request fails or returns a non-success status code.
final class PekodexHttpException extends PekodexException {
  const PekodexHttpException(
    super.message, {
    required this.url,
    this.statusCode,
    this.responseBody,
    super.cause,
  });

  final Uri url;
  final int? statusCode;
  final String? responseBody;
}

/// Thrown when a source responds with a WAF/anti-bot challenge (e.g., Cloudflare, DDoS-Guard).
final class PekodexWafException extends PekodexHttpException {
  const PekodexWafException(
    super.message, {
    required super.url,
    required this.wafProvider,
    super.statusCode,
    super.responseBody,
  });

  final String wafProvider;
}

/// Thrown when a requested operation is not defined by the source manifest.
final class PekodexOperationNotSupportedException extends PekodexException {
  const PekodexOperationNotSupportedException(this.sourceId, this.operation)
    : super('Source "$sourceId" does not define operation "$operation".');

  final String sourceId;
  final String operation;
}

/// Thrown when data extraction or transformation fails unexpectedly.
final class PekodexExtractionException extends PekodexException {
  const PekodexExtractionException(super.message, {super.cause});
}

/// Thrown when an outbound request or rate-limit wait is cancelled via [PekodexCancelToken].
final class PekodexCancelledException extends PekodexException {
  const PekodexCancelledException([super.message = 'Request cancelled.']);
}
