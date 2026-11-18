import 'package:flutter/widgets.dart';

import '../core/network/api_exception.dart';
import 'gen/app_localizations.dart';

export 'gen/app_localizations.dart';
export 'message_text.dart';

extension L10nContext on BuildContext {
  /// Short access to translations: `context.l10n.analysisTitle`.
  AppLocalizations get l10n => AppLocalizations.of(this);
}

extension ApiErrorText on AppLocalizations {
  /// Message for an API error in the user's language. The server's English
  /// message is ignored; only its error code is used.
  String apiError(Object error) {
    if (error is! ApiException) return errGeneric;
    return switch (error.code) {
      ApiErrorCode.unauthorized => errSession,
      ApiErrorCode.invalidImage => errInvalidImage,
      ApiErrorCode.imageTooLarge => errImageTooLarge,
      ApiErrorCode.productNotDetected => errProductNotDetected,
      ApiErrorCode.notARoom => errNotARoom,
      ApiErrorCode.invalidDimensions => valDimension,
      ApiErrorCode.notFound => errNotFound,
      ApiErrorCode.modelUnavailable => errService,
      ApiErrorCode.network => errOffline,
      ApiErrorCode.timeout => errTimeout,
      ApiErrorCode.storageError || ApiErrorCode.databaseError => errSaveFailed,
      ApiErrorCode.validationError => errInvalidInput,
      ApiErrorCode.internalError => errGeneric,
    };
  }
}
