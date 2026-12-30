import 'dart:async';

import 'package:flutter/material.dart';
import 'package:furpa_merkez_terminal/shared/widgets/terminal_save_summary.dart';

typedef TerminalCreateSubmitHandler<TResult> =
    Future<bool> Function(TResult result);

abstract final class TerminalCreateSubmitScope {
  static bool hasPendingLookup(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_TerminalCreateSubmitInherited>()
          ?.hasPendingLookup ??
      false;

  static Future<void> runLookup(
    BuildContext context,
    Future<void> Function() lookup,
  ) {
    final scope = context
        .getInheritedWidgetOfExactType<_TerminalCreateSubmitInherited>();
    return scope == null ? lookup() : scope.runLookup(lookup);
  }

  static void reportDraftPersistence(
    BuildContext context,
    Object? error, {
    required Future<void> Function() retry,
  }) {
    if (!context.mounted) return;
    final scope = context
        .getInheritedWidgetOfExactType<_TerminalCreateSubmitInherited>();
    scope?.reportDraftPersistence(error, retry);
  }

  static Future<bool> submit<TResult>(
    BuildContext context,
    TResult result, {
    TerminalSaveSummary? summary,
    Future<void> Function()? prepare,
  }) async {
    final scope = context
        .dependOnInheritedWidgetOfExactType<_TerminalCreateSubmitInherited>();
    if (scope == null) {
      if (summary != null && !await summary.confirm(context)) return false;
      if (!context.mounted) return false;
      await prepare?.call();
      if (!context.mounted) return false;
      Navigator.of(context).pop(result);
      return true;
    }
    return scope.submit(result, prepare, summary);
  }
}

Future<TResult?> openTerminalCreatePage<TResult>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  TerminalCreateSubmitHandler<TResult>? onSubmit,
  bool localSaveOnly = false,
}) {
  return Navigator.of(context).push<TResult>(
    MaterialPageRoute<TResult>(
      fullscreenDialog: true,
      settings: RouteSettings(name: title),
      builder: (context) => _TerminalCreatePage<TResult>(
        builder: builder,
        onSubmit: onSubmit,
        localSaveOnly: localSaveOnly,
      ),
    ),
  );
}

class _TerminalCreatePage<TResult> extends StatefulWidget {
  const _TerminalCreatePage({
    required this.builder,
    required this.onSubmit,
    required this.localSaveOnly,
  });

  final WidgetBuilder builder;
  final TerminalCreateSubmitHandler<TResult>? onSubmit;
  final bool localSaveOnly;

  @override
  State<_TerminalCreatePage<TResult>> createState() =>
      _TerminalCreatePageState<TResult>();
}

class _TerminalCreatePageState<TResult>
    extends State<_TerminalCreatePage<TResult>> {
  bool _isSubmitting = false;
  _TerminalCreateSubmitPhase _submitPhase =
      _TerminalCreateSubmitPhase.preparing;
  Timer? _phaseTimer;
  int _pendingLookups = 0;
  Object? _draftSaveError;
  Future<void> Function()? _retryDraftSave;
  bool _isRetryingDraftSave = false;

  Future<void> _runLookup(Future<void> Function() lookup) async {
    if (_isSubmitting) return;
    setState(() => _pendingLookups += 1);
    try {
      await lookup();
    } finally {
      if (mounted) setState(() => _pendingLookups -= 1);
    }
  }

  void _reportDraftPersistence(Object? error, Future<void> Function() retry) {
    if (!mounted) return;
    _retryDraftSave = retry;
    if ((_draftSaveError == null) == (error == null)) return;
    setState(() => _draftSaveError = error);
  }

  Future<void> _retryDraftPersistence() async {
    final retry = _retryDraftSave;
    if (retry == null || _isRetryingDraftSave) return;
    setState(() => _isRetryingDraftSave = true);
    try {
      await retry();
      if (mounted) setState(() => _draftSaveError = null);
    } catch (error) {
      if (mounted) setState(() => _draftSaveError = error);
    } finally {
      if (mounted) setState(() => _isRetryingDraftSave = false);
    }
  }

  @override
  void dispose() {
    _phaseTimer?.cancel();
    super.dispose();
  }

  Future<bool> _submit(
    Object? value,
    Future<void> Function()? prepare,
    TerminalSaveSummary? summary,
  ) async {
    if (_pendingLookups > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Urun aramasi tamamlandiktan sonra kaydedin.'),
        ),
      );
      return false;
    }
    final submit = widget.onSubmit;
    if (value is! TResult || _isSubmitting) {
      return false;
    }
    if (summary != null) {
      if (!await summary.confirm(context) ||
          !mounted ||
          _pendingLookups > 0 ||
          _isSubmitting) {
        return false;
      }
    }
    if (submit == null) {
      Navigator.of(context).pop(value);
      return true;
    }
    _phaseTimer?.cancel();
    setState(() {
      _isSubmitting = true;
      _submitPhase = _TerminalCreateSubmitPhase.preparing;
    });
    try {
      await prepare?.call();
    } catch (error, stackTrace) {
      if (!mounted) return false;
      debugPrint('Create page local preparation failed: $error');
      debugPrintStack(stackTrace: stackTrace);
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Bilgiler cihaz taslagina yazilamadi. Islem sunucuya '
            'gonderilmedi. Cihaz depolamasini kontrol edip Kaydet '
            'dugmesine yeniden basin.',
          ),
        ),
      );
      return false;
    }

    try {
      if (!mounted) return false;
      setState(() => _submitPhase = _TerminalCreateSubmitPhase.sending);
      if (!widget.localSaveOnly) {
        _phaseTimer = Timer(const Duration(seconds: 2), () {
          if (!mounted || !_isSubmitting) return;
          setState(() => _submitPhase = _TerminalCreateSubmitPhase.waiting);
        });
      }
      final completed = await submit(value);
      if (!mounted) return completed;
      _phaseTimer?.cancel();
      if (completed) {
        Navigator.of(context).pop();
        return true;
      }
      setState(() => _isSubmitting = false);
      return false;
    } catch (error, stackTrace) {
      if (!mounted) return false;
      _phaseTimer?.cancel();
      debugPrint('Create page submit failed unexpectedly: $error');
      debugPrintStack(stackTrace: stackTrace);
      setState(() => _isSubmitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            widget.localSaveOnly
                ? 'Cihaza kaydedilemedi. Formu kapatmadan cihaz depolamasini kontrol edip yeniden deneyin. Sunucuya gonderim yapilmadi.'
                : 'Kayit tamamlanamadi. Bilgiler ekranda korunuyor. '
                      'Sonucu kontrol etmeden Kaydet dugmesine yeniden basmayin.',
          ),
        ),
      );
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);

    return PopScope<TResult>(
      canPop: !_isSubmitting,
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        backgroundColor: theme.colorScheme.surfaceContainerLowest,
        body: MediaQuery(
          data: mediaQuery,
          child: Theme(
            data: theme.copyWith(
              inputDecorationTheme: theme.inputDecorationTheme.copyWith(
                filled: true,
                fillColor: theme.colorScheme.surface,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 9,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(
                    color: theme.colorScheme.outlineVariant.withAlpha(120),
                  ),
                ),
              ),
              filledButtonTheme: FilledButtonThemeData(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  textStyle: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  textStyle: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              iconButtonTheme: IconButtonThemeData(
                style: IconButton.styleFrom(
                  minimumSize: const Size(42, 42),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
            child: Stack(
              children: <Widget>[
                _TerminalCreateSubmitInherited(
                  submit: _submit,
                  hasPendingLookup: _pendingLookups > 0,
                  runLookup: _runLookup,
                  reportDraftPersistence: _reportDraftPersistence,
                  child: IgnorePointer(
                    ignoring: _isSubmitting,
                    child: ExcludeFocus(
                      excluding: _isSubmitting,
                      child: SafeArea(
                        top: true,
                        bottom: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_draftSaveError != null)
                              Material(
                                color: theme.colorScheme.errorContainer,
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    left: 8,
                                    right: 4,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            Icons.warning_amber_rounded,
                                            color: theme
                                                .colorScheme
                                                .onErrorContainer,
                                          ),
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              'Taslak cihaza kaydedilemedi. Formu kapatmadan depolamayi kontrol edin.',
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                    color: theme
                                                        .colorScheme
                                                        .onErrorContainer,
                                                  ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton(
                                          onPressed: _isRetryingDraftSave
                                              ? null
                                              : _retryDraftPersistence,
                                          child: const Text('Tekrar Dene'),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            Expanded(child: Builder(builder: widget.builder)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (_isSubmitting) ...<Widget>[
                  const ModalBarrier(dismissible: false, color: Colors.black38),
                  Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 310),
                      margin: const EdgeInsets.all(24),
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(blurRadius: 18, color: Color(0x33000000)),
                        ],
                      ),
                      child: Row(
                        children: <Widget>[
                          const SizedBox.square(
                            dimension: 24,
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: _SubmitStatus(
                              local: widget.localSaveOnly,
                              phase: _submitPhase,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SubmitStatus extends StatefulWidget {
  const _SubmitStatus({required this.local, required this.phase});
  final bool local;
  final _TerminalCreateSubmitPhase phase;
  @override
  State<_SubmitStatus> createState() => _SubmitStatusState();
}

class _SubmitStatusState extends State<_SubmitStatus> {
  late final Timer _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.local
        ? 'Cihaza kaydediliyor...'
        : widget.phase.message;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            key: const ValueKey<String>('terminal-create-submit-status'),
          ),
          if (_timer.tick >= 2)
            Text(
              '${_timer.tick} sn',
              style: Theme.of(context).textTheme.labelLarge,
            ),
        ],
      ),
    );
  }
}

enum _TerminalCreateSubmitPhase { preparing, sending, waiting }

extension on _TerminalCreateSubmitPhase {
  String get message => switch (this) {
    _TerminalCreateSubmitPhase.preparing => 'Bilgiler hazirlaniyor...',
    _TerminalCreateSubmitPhase.sending => 'Sunucuya gonderiliyor...',
    _TerminalCreateSubmitPhase.waiting =>
      'Sunucudan kayit sonucu bekleniyor. Lutfen bekleyin.',
  };
}

class _TerminalCreateSubmitInherited extends InheritedWidget {
  const _TerminalCreateSubmitInherited({
    required this.submit,
    required this.hasPendingLookup,
    required this.runLookup,
    required this.reportDraftPersistence,
    required super.child,
  });

  final Future<bool> Function(
    Object? value,
    Future<void> Function()? prepare,
    TerminalSaveSummary? summary,
  )
  submit;
  final bool hasPendingLookup;
  final Future<void> Function(Future<void> Function()) runLookup;
  final void Function(Object?, Future<void> Function()) reportDraftPersistence;

  @override
  bool updateShouldNotify(_TerminalCreateSubmitInherited oldWidget) =>
      oldWidget.hasPendingLookup != hasPendingLookup;
}
