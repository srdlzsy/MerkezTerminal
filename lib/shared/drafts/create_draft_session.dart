import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft.dart';
import 'package:furpa_merkez_terminal/shared/drafts/create_draft_repository.dart';

class CreateDraftSession with WidgetsBindingObserver {
  CreateDraftSession({
    required this.draft,
    required this.repository,
    required this.hasContent,
    required this.buildPayload,
    required this.buildTitle,
    this.onPersistenceChanged,
  }) {
    WidgetsBinding.instance.addObserver(this);
  }

  final CreateDraft? draft;
  final CreateDraftRepository? repository;
  final bool Function() hasContent;
  final Map<String, dynamic> Function() buildPayload;
  final String Function() buildTitle;
  final void Function(Object? error)? onPersistenceChanged;

  Timer? _timer;
  Future<void> _saveQueue = Future<void>.value();
  bool _dirty = true;
  bool _submitted = false;
  bool _disposed = false;
  bool _hasPersistenceError = false;

  void _reportPersistence(Object? error) {
    final hasError = error != null;
    if (_disposed || _hasPersistenceError == hasError) return;
    _hasPersistenceError = hasError;
    onPersistenceChanged?.call(error);
  }

  void listenTo(Iterable<TextEditingController> controllers) {
    for (final controller in controllers) {
      controller.addListener(scheduleSave);
    }
  }

  void scheduleSave() {
    if (_disposed || _submitted || draft == null || repository == null) {
      return;
    }

    _dirty = true;
    _timer?.cancel();
    // Large PDA forms can contain thousands of product rows. Coalesce rapid
    // scanner/text changes so the full draft is not serialized on every key.
    _timer = Timer(const Duration(milliseconds: 300), () {
      unawaited(_flushInBackground());
    });
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;

    final currentDraft = draft;
    final currentRepository = repository;
    if (currentDraft == null || currentRepository == null || !_dirty) {
      return _saveQueue;
    }

    _dirty = false;
    final shouldKeep = hasContent();
    final payload = buildPayload();
    final title = buildTitle();
    Future<void> persist() async {
      try {
        if (!shouldKeep) {
          await currentRepository.deleteDraft(currentDraft.id);
          _reportPersistence(null);
          return;
        }

        await currentRepository.saveDraft(
          currentDraft.copyWith(
            title: title,
            updatedAt: DateTime.now(),
            payload: payload,
          ),
        );
        _reportPersistence(null);
      } catch (error) {
        _dirty = true;
        _reportPersistence(error);
        rethrow;
      }
    }

    // A failed background write must not poison every later autosave.
    _saveQueue = _saveQueue.then(
      (_) => persist(),
      onError: (error, stackTrace) => persist(),
    );
    return _saveQueue;
  }

  Future<void> complete() async {
    _timer?.cancel();
    await flush();
    _submitted = true;
  }

  Future<void> _flushInBackground() async {
    try {
      await flush();
    } catch (error, stackTrace) {
      debugPrint('Draft autosave failed; changes remain dirty: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  void markSubmittedWithoutFlush() {
    _timer?.cancel();
    _timer = null;
    _dirty = false;
    _submitted = true;
  }

  void resumeAfterFailedSubmit() {
    _submitted = false;
    _dirty = true;
  }

  void dispose() {
    if (_disposed) {
      return;
    }

    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    if (!_submitted) {
      unawaited(_flushInBackground());
    }
    _disposed = true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      _timer?.cancel();
      if (!_submitted) {
        unawaited(_flushInBackground());
      }
    }
  }
}
