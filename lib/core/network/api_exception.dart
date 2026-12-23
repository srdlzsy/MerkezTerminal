class ApiException implements Exception {
  const ApiException({
    required this.statusCode,
    required this.title,
    this.detail,
    this.errorCode,
    this.retryable,
    this.retryAfterSeconds,
    this.relatedClientRequestId,
    this.correlationId,
    this.recoveryState,
    this.recommendedAction,
  });

  static const int maxSummaryFragments = 4;

  final int statusCode;
  final String title;
  final String? detail;
  final String? errorCode;
  final bool? retryable;
  final int? retryAfterSeconds;
  final String? relatedClientRequestId;
  final String? correlationId;
  final String? recoveryState;
  final String? recommendedAction;

  bool get isTransient =>
      statusCode == 0 ||
      statusCode == 408 ||
      statusCode == 429 ||
      (statusCode >= 500 && statusCode < 600);

  String get message {
    final localizedTitle = userFacingTitle(statusCode, title);
    final normalizedDetail = userFacingDetail(statusCode, detail)?.trim();
    final baseMessage = normalizedDetail == null || normalizedDetail.isEmpty
        ? localizedTitle
        : '$localizedTitle: $normalizedDetail';

    return messageWithSupportCode(baseMessage);
  }

  static String userFacingTitle(int statusCode, String value) {
    final trimmed = value.trim();
    final normalized = trimmed.toLowerCase();
    final isGenericEnglishTitle = const <String>{
      'bad request',
      'unauthorized',
      'forbidden',
      'not found',
      'conflict',
      'bad gateway',
      'service unavailable',
      'gateway timeout',
      'internal server error',
      'server error',
      'timeout',
      'request failed',
      'istek basarisiz',
    }.contains(normalized);

    if (_mustMaskAllServerDetail(statusCode)) {
      return 'Sunucu hatasi';
    }

    if (!isGenericEnglishTitle &&
        trimmed.isNotEmpty &&
        !isTechnicalOrSensitive(trimmed)) {
      return trimmed;
    }

    return switch (statusCode) {
      0 => 'Baglanti hatasi',
      400 => 'Gecersiz istek',
      401 => 'Oturum gecersiz',
      403 => 'Yetki yetersiz',
      404 => 'Kayit bulunamadi',
      409 => 'Islem cakismasi',
      502 => 'Dis servis hatasi',
      503 => 'Servis gecici olarak kullanilamiyor',
      504 => 'Islem zaman asimina ugradi',
      _ when statusCode >= 500 => 'Sunucu hatasi',
      _ => 'Islem tamamlanamadi',
    };
  }

  static String? userFacingDetail(int statusCode, String? value) {
    final normalized = value?.trim() ?? '';
    if (_mustMaskAllServerDetail(statusCode)) {
      return fallbackDetail(statusCode);
    }

    if (normalized.isNotEmpty &&
        !isTechnicalOrSensitive(normalized) &&
        !_isGenericSingleWordAuthToken(normalized)) {
      return normalized;
    }

    return fallbackDetail(statusCode, rawFallback: normalized);
  }

  /// Evaluates each detail/validation fragment independently so one technical
  /// fragment never hides valid user-facing business messages.
  static String? resolveDetailFragments(
    int statusCode,
    Iterable<String> fragments,
  ) {
    if (_mustMaskAllServerDetail(statusCode)) {
      return fallbackDetail(statusCode);
    }

    final kept = <String>[];
    final seen = <String>{};

    for (final raw in fragments) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        continue;
      }

      if (isTechnicalOrSensitive(trimmed) ||
          _isGenericSingleWordAuthToken(trimmed)) {
        continue;
      }

      final dedupeKey = trimmed.toLowerCase();
      if (seen.add(dedupeKey)) {
        kept.add(trimmed);
      }
    }

    if (kept.isEmpty) {
      return fallbackDetail(statusCode);
    }

    if (kept.length <= maxSummaryFragments) {
      return kept.join(' | ');
    }

    final visible = kept.take(maxSummaryFragments).join(' | ');
    final remaining = kept.length - maxSummaryFragments;
    return '$visible (+$remaining hata)';
  }

  static String? fallbackDetail(int statusCode, {String rawFallback = ''}) {
    return switch (statusCode) {
      0 =>
        'Sunucuya baglanilamadi. Internet baglantisini kontrol edip yeniden deneyin.',
      400 => 'Eksik veya hatali alanlari kontrol edip yeniden kaydedin.',
      401 => 'Oturumunuzun suresi dolmus olabilir. Lutfen tekrar giris yapin.',
      403 => 'Bu islemi yapmak icin yetkiniz bulunmuyor.',
      404 => 'Aradiginiz kayit bulunamadi. Listeyi yenileyip kontrol edin.',
      409 =>
        'Islem mevcut bir kayitla veya devam eden baska bir islemle cakisti. Ekrani yenileyip kontrol edin.',
      502 =>
        'Bagli dis servisten yanit alinamadi. Kisa bir sure sonra yeniden deneyin.',
      503 =>
        'Sunucu gecici olarak kullanilamiyor. Kisa bir sure sonra yeniden deneyin.',
      504 =>
        'Islem zamaninda tamamlanamadi. Kisa bir sure sonra yeniden deneyin.',
      _ when statusCode >= 500 =>
        'Beklenmeyen bir sunucu hatasi olustu. Yeniden deneyin; sorun surerse destek kodunu yetkiliye iletin.',
      _ => rawFallback.isEmpty ? null : rawFallback,
    };
  }

  static String formatFieldPath(String field) {
    var normalized = field.trim();
    if (normalized.isEmpty || normalized == r'$') {
      return '';
    }

    if (normalized.startsWith(r'$.')) {
      normalized = normalized.substring(2);
    }

    final segments = normalized
        .split('.')
        .map((segment) => segment.trim())
        .where((segment) => segment.isNotEmpty)
        .toList();
    if (segments.isEmpty) {
      return '';
    }

    final parts = <String>[];
    for (final segment in segments) {
      final indexed = _indexedSegmentPattern.firstMatch(segment);
      if (indexed != null) {
        final name = indexed.group(1) ?? '';
        final index = int.tryParse(indexed.group(2) ?? '');
        if (index != null && index >= 0) {
          final label = _translateFieldSegment(name);
          parts.add('$label ${index + 1}');
          continue;
        }
      }

      if (segment.toLowerCase() == 'request' && segments.length > 1) {
        continue;
      }

      parts.add(_translateFieldSegment(segment));
    }

    return parts.join(' - ');
  }

  static String formatValidationEntry(String field, String message) {
    final trimmedMessage = message.trim();
    if (trimmedMessage.isEmpty) {
      return '';
    }

    final label = formatFieldPath(field);
    if (label.isEmpty ||
        trimmedMessage.toLowerCase().startsWith(label.toLowerCase())) {
      return trimmedMessage;
    }

    return '$label: $trimmedMessage';
  }

  static bool isTechnicalOrSensitive(String value) {
    final normalized = value.toLowerCase();
    if (_uncPathPattern.hasMatch(value) ||
        _windowsDrivePathPattern.hasMatch(value) ||
        _unixSystemPathPattern.hasMatch(value)) {
      return true;
    }

    return const <String>[
      'unexpected error',
      'execution strategy',
      'user-initiated transaction',
      'null check operator',
      'null reference',
      'nullreferenceexception',
      'object reference not set',
      'stack trace',
      '.cs:line ',
      'socketexception',
      'clientexception',
      'httprequestexception',
      'typeerror',
      'nosuchmethoderror',
      'rangeerror',
      'duplicate key',
      'primary key',
      'foreign key',
      'unique index',
      'unique constraint',
      'sqlexception',
      'sql server',
      'deadlock',
      'incorrect syntax',
      'invalid column name',
      'invalid object name',
      'command timeout',
      '<html>',
      '<!doctype',
    ].any(normalized.contains);
  }

  static bool _isGenericSingleWordAuthToken(String value) {
    return const <String>{
      'expired',
      'unauthorized',
      'forbidden',
    }.contains(value.trim().toLowerCase());
  }

  static bool _mustMaskAllServerDetail(int statusCode) =>
      statusCode >= 500 &&
      statusCode != 502 &&
      statusCode != 503 &&
      statusCode != 504;

  static String _translateFieldSegment(String segment) {
    final compact = segment
        .trim()
        .replaceAll('_', '')
        .replaceAll('-', '')
        .replaceAll(' ', '')
        .toLowerCase();
    return _fieldLabels[compact] ?? segment.trim();
  }

  static final RegExp _indexedSegmentPattern = RegExp(
    r'^([A-Za-z_][A-Za-z0-9_]*)\[(\d+)\]$',
  );
  static final RegExp _uncPathPattern = RegExp(r'\\\\[A-Za-z0-9_.-]+\\[^\s]+');
  static final RegExp _windowsDrivePathPattern = RegExp(r'\b[A-Za-z]:\\[^\s]+');
  static final RegExp _unixSystemPathPattern = RegExp(
    r'(?:^|\s)/(?:var|srv|etc|usr|opt|home|root|tmp)/[^\s]+',
    caseSensitive: false,
  );

  static const Map<String, String> _fieldLabels = <String, String>{
    'acceptor': 'Kontrol Eden',
    'amount': 'Tutar',
    'barcode': 'Barkod',
    'barcodes': 'Barkodlar',
    'branchno': 'Şube No',
    'casecount': 'Kasa Sayısı',
    'cashno': 'Kasa No',
    'creator': 'Tespit Eden',
    'customercode': 'Cari Kod',
    'deliverer': 'Teslim Eden',
    'deliverydate': 'Teslim Tarihi',
    'description': 'Açıklama',
    'description1': 'Açıklama 1',
    'description2': 'Açıklama 2',
    'details': 'Satır',
    'documentdate': 'Belge Tarihi',
    'documentno': 'Belge No',
    'documentorderno': 'Belge Sıra No',
    'documentserie': 'Belge Seri',
    'drivernamesurname': 'Şoför Adı Soyadı',
    'drivertckn': 'Şoför TCKN',
    'email': 'E-posta',
    'enddate': 'Bitiş Tarihi',
    'items': 'Satır',
    'lines': 'Satır',
    'lotno': 'Lot No',
    'modelkodu': 'Model Kodu',
    'movementdate': 'Hareket Tarihi',
    'orderguid': 'Sipariş Satırı',
    'orderlines': 'Satır',
    'packagecode': 'Model Kodu',
    'partycode': 'Parti Kodu',
    'password': 'Şifre',
    'plaque': 'Plaka',
    'platenumber': 'Plaka',
    'price': 'Fiyat',
    'products': 'Satır',
    'projectcode': 'Proje Kodu',
    'quantity': 'Miktar',
    'receiver': 'Teslim Alan',
    'satirlar': 'Satır',
    'sourcewarehouseno': 'Kaynak Depo',
    'startdate': 'Başlangıç Tarihi',
    'stockcode': 'Stok Kodu',
    'targetwarehouseno': 'Hedef Depo',
    'tckn': 'TCKN',
    'totalamount': 'Toplam Tutar',
    'totalquantity': 'Toplam Miktar',
    'unitno': 'Birim',
    'unitpointer': 'Birim',
    'unitprice': 'Birim Fiyat',
    'username': 'Kullanıcı Adı',
    'warehouseno': 'Depo No',
    'warehouseorderlineguid': 'Sipariş Satırı',
  };

  String messageWithSupportCode(String value) {
    final normalizedCorrelationId = correlationId?.trim() ?? '';
    if (normalizedCorrelationId.isEmpty ||
        value.contains('Destek kodu: $normalizedCorrelationId')) {
      return value;
    }

    return '$value\nDestek kodu: $normalizedCorrelationId';
  }

  @override
  String toString() => message;
}

String userFacingErrorMessage(Object error) {
  if (error is ApiException) {
    return error.message;
  }

  final raw = error.toString().replaceFirst('Exception: ', '').trim();
  if (raw.isEmpty || ApiException.isTechnicalOrSensitive(raw)) {
    return 'Islem sirasinda beklenmeyen bir hata olustu. Formdaki bilgiler korundu; yeniden deneyin.';
  }

  return raw;
}
