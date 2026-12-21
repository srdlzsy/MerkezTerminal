import 'dart:async';

import 'package:flutter/foundation.dart';

void refreshAfterSuccessfulCreate(Future<void> Function() refresh) {
  unawaited(_refresh(refresh));
}

Future<void> _refresh(Future<void> Function() refresh) async {
  try {
    await refresh();
  } on Object catch (error, stackTrace) {
    debugPrint('Create succeeded but list refresh failed: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
}
