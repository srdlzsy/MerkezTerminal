import 'package:furpa_merkez_terminal/core/network/api_client.dart';
import 'package:furpa_merkez_terminal/shared/data/barcode_resolution_models.dart';

class WarehouseOrderListFilter {
  const WarehouseOrderListFilter({
    required this.startDate,
    required this.endDate,
    this.warehouseNo,
  });

  final DateTime startDate;
  final DateTime endDate;
  final String? warehouseNo;

  Map<String, String> toQueryParameters() {
    return <String, String>{
      'StartDate': _toApiDate(startDate),
      'EndDate': _toApiDate(endDate),
      if (warehouseNo != null && warehouseNo!.trim().isNotEmpty)
        'WarehouseNo': warehouseNo!.trim(),
    };
  }
}

class WarehouseOrderCreateRequest {
  const WarehouseOrderCreateRequest({
    required this.outWarehouseNo,
    required this.orderDate,
    required this.deliveryDate,
    required this.description,
    required this.lines,
    this.clientRequestId,
    this.forceCreateNew = false,
  });

  final int outWarehouseNo;
  final DateTime orderDate;
  final DateTime deliveryDate;
  final String description;
  final List<WarehouseOrderCreateLine> lines;
  final String? clientRequestId;
  final bool forceCreateNew;

  WarehouseOrderCreateRequest copyWith({
    String? clientRequestId,
    bool? forceCreateNew,
  }) {
    return WarehouseOrderCreateRequest(
      outWarehouseNo: outWarehouseNo,
      orderDate: orderDate,
      deliveryDate: deliveryDate,
      description: description,
      lines: lines,
      clientRequestId: clientRequestId ?? this.clientRequestId,
      forceCreateNew: forceCreateNew ?? this.forceCreateNew,
    );
  }

  JsonMap toJson() {
    return <String, dynamic>{
      if (clientRequestId != null && clientRequestId!.trim().isNotEmpty)
        'clientRequestId': clientRequestId!.trim(),
      if (forceCreateNew) 'forceCreateNew': true,
      'outWarehouseNo': outWarehouseNo,
      'orderDate': _toApiDate(orderDate),
      'deliveryDate': _toApiDate(deliveryDate),
      'description': description,
      'lines': lines.map((item) => item.toJson()).toList(growable: false),
    };
  }

  factory WarehouseOrderCreateRequest.fromJson(JsonMap json) {
    final rawLines = json['lines'];
    return WarehouseOrderCreateRequest(
      clientRequestId: _readString(json['clientRequestId']).trim().isEmpty
          ? null
          : _readString(json['clientRequestId']).trim(),
      forceCreateNew: json['forceCreateNew'] == true,
      outWarehouseNo: _readInt(json['outWarehouseNo']),
      orderDate: _readDate(json['orderDate']) ?? DateTime.now(),
      deliveryDate: _readDate(json['deliveryDate']) ?? DateTime.now(),
      description: _readString(json['description']),
      lines: rawLines is List
          ? rawLines
                .whereType<Map>()
                .map(
                  (item) => WarehouseOrderCreateLine.fromJson(
                    item.map((key, value) => MapEntry(key.toString(), value)),
                  ),
                )
                .toList(growable: false)
          : const <WarehouseOrderCreateLine>[],
    );
  }
}

class WarehouseOrderCreateLine {
  const WarehouseOrderCreateLine({
    required this.stockCode,
    required this.quantity,
    required this.recommendedQuantity,
    required this.unitPrice,
    required this.unitPointer,
    required this.description,
    required this.packageCode,
    required this.projectCode,
    required this.responsibilityCenter,
    this.greenGrocerCase,
  });

  final String stockCode;
  final double quantity;
  final double recommendedQuantity;
  final double unitPrice;
  final int unitPointer;
  final String description;
  final String packageCode;
  final String projectCode;
  final String responsibilityCenter;
  final WarehouseOrderLineGreenGrocerCase? greenGrocerCase;

  JsonMap toJson() {
    return <String, dynamic>{
      'stockCode': stockCode,
      'quantity': quantity,
      'recommendedQuantity': recommendedQuantity,
      'unitPrice': unitPrice,
      'unitPointer': unitPointer,
      'description': description,
      'packageCode': packageCode,
      'projectCode': projectCode,
      'responsibilityCenter': responsibilityCenter,
      if (greenGrocerCase != null)
        'greenGrocerCase': greenGrocerCase!.toCreateJson(),
    };
  }

  factory WarehouseOrderCreateLine.fromJson(JsonMap json) {
    return WarehouseOrderCreateLine(
      stockCode: _readString(json['stockCode']),
      quantity: _readDouble(json['quantity']),
      recommendedQuantity: _readDouble(json['recommendedQuantity']),
      unitPrice: _readDouble(json['unitPrice']),
      unitPointer: _readInt(json['unitPointer']),
      description: _readString(json['description']),
      packageCode: _readString(json['packageCode']),
      projectCode: _readString(json['projectCode']),
      responsibilityCenter: _readString(json['responsibilityCenter']),
      greenGrocerCase: _readGreenGrocerCase(json['greenGrocerCase']),
    );
  }
}

class WarehouseOrderLineGreenGrocerCase {
  const WarehouseOrderLineGreenGrocerCase({
    required this.inputQuantity,
    required this.inputMode,
    required this.conversionMode,
    required this.estimatedQuantity,
    required this.microUnit,
    this.averageKgPerCase,
    this.unitsPerCase,
    required this.averageSource,
    this.averageRecordCount,
    this.averageCaseCount,
    this.coefficientOfVariation,
    required this.confidence,
    this.requiresManualApproval = false,
    this.allowOrderLinking = false,
    this.overDeliveryTolerancePercent = 20,
    this.severeOverDeliveryMultiplier = 1.5,
    this.actualShippedQuantity,
    this.actualShippedCaseCount,
    this.status = '',
    this.calculationTier,
    this.averageWindowDaysUsed,
    this.labelAgeDays,
    this.priorAverageKgPerCase,
    this.driftPercent,
    this.manualApprovalConfirmed = false,
    this.approvedKgPerCase,
    this.isCaseCountEstimated = false,
  });

  final double inputQuantity;
  final String inputMode;
  final String conversionMode;
  final double estimatedQuantity;
  final String microUnit;
  final double? averageKgPerCase;
  final double? unitsPerCase;
  final String averageSource;
  final int? averageRecordCount;
  final double? averageCaseCount;
  final double? coefficientOfVariation;
  final String confidence;
  final bool requiresManualApproval;
  final bool allowOrderLinking;
  final double overDeliveryTolerancePercent;
  final double severeOverDeliveryMultiplier;
  final double? actualShippedQuantity;
  final double? actualShippedCaseCount;
  final String status;
  final String? calculationTier;
  final int? averageWindowDaysUsed;
  final int? labelAgeDays;
  final double? priorAverageKgPerCase;
  final double? driftPercent;
  final bool manualApprovalConfirmed;
  final double? approvedKgPerCase;
  final bool isCaseCountEstimated;

  String get displayInputMode {
    return switch (inputMode.trim().toLowerCase()) {
      'case' => 'kasa',
      'pack' => 'koli',
      'piece' => 'adet',
      'kgdirect' => 'kg',
      'sarf' => 'sarf',
      final value when value.isNotEmpty => value,
      _ => 'kasa',
    };
  }

  JsonMap toCreateJson() {
    return <String, dynamic>{
      'inputQuantity': inputQuantity,
      'inputMode': inputMode,
      'conversionMode': conversionMode,
      'microUnit': microUnit,
      'estimatedQuantity': estimatedQuantity,
      if (averageKgPerCase != null) 'averageKgPerCase': averageKgPerCase,
      if (unitsPerCase != null) 'unitsPerCase': unitsPerCase,
      'averageSource': averageSource,
      if (averageRecordCount != null) 'averageRecordCount': averageRecordCount,
      if (averageCaseCount != null) 'averageCaseCount': averageCaseCount,
      if (coefficientOfVariation != null)
        'coefficientOfVariation': coefficientOfVariation,
      'confidence': confidence,
      'requiresManualApproval': requiresManualApproval,
      'allowOrderLinking': allowOrderLinking,
      'overDeliveryTolerancePercent': overDeliveryTolerancePercent,
      'severeOverDeliveryMultiplier': severeOverDeliveryMultiplier,
      if (calculationTier != null && calculationTier!.trim().isNotEmpty)
        'calculationTier': calculationTier,
      if (averageWindowDaysUsed != null)
        'averageWindowDaysUsed': averageWindowDaysUsed,
      if (labelAgeDays != null) 'labelAgeDays': labelAgeDays,
      if (priorAverageKgPerCase != null)
        'priorAverageKgPerCase': priorAverageKgPerCase,
      if (driftPercent != null) 'driftPercent': driftPercent,
      if (manualApprovalConfirmed) 'manualApprovalConfirmed': true,
      if (approvedKgPerCase != null) 'approvedKgPerCase': approvedKgPerCase,
      if (isCaseCountEstimated) 'isCaseCountEstimated': true,
    };
  }

  JsonMap toJson() {
    return <String, dynamic>{
      ...toCreateJson(),
      if (actualShippedQuantity != null)
        'actualShippedQuantity': actualShippedQuantity,
      if (actualShippedCaseCount != null)
        'actualShippedCaseCount': actualShippedCaseCount,
      if (status.trim().isNotEmpty) 'status': status,
    };
  }

  factory WarehouseOrderLineGreenGrocerCase.fromJson(JsonMap json) {
    return WarehouseOrderLineGreenGrocerCase(
      inputQuantity: _readDouble(json['inputQuantity']),
      inputMode: _readString(json['inputMode']),
      conversionMode: _readString(json['conversionMode']),
      estimatedQuantity: _readDouble(json['estimatedQuantity']),
      microUnit: _readString(json['microUnit']),
      averageKgPerCase: _readNullableDouble(json['averageKgPerCase']),
      unitsPerCase: _readNullableDouble(json['unitsPerCase']),
      averageSource: _readString(json['averageSource']),
      averageRecordCount: _readNullableInt(json['averageRecordCount']),
      averageCaseCount: _readNullableDouble(json['averageCaseCount']),
      coefficientOfVariation: _readNullableDouble(
        json['coefficientOfVariation'],
      ),
      confidence: _readString(json['confidence']),
      requiresManualApproval: _readBool(json['requiresManualApproval']),
      allowOrderLinking: _readBool(json['allowOrderLinking']),
      overDeliveryTolerancePercent:
          _readNullableDouble(json['overDeliveryTolerancePercent']) ?? 20,
      severeOverDeliveryMultiplier:
          _readNullableDouble(json['severeOverDeliveryMultiplier']) ?? 1.5,
      actualShippedQuantity: _readNullableDouble(json['actualShippedQuantity']),
      actualShippedCaseCount: _readNullableDouble(
        json['actualShippedCaseCount'],
      ),
      status: _readString(json['status']),
      calculationTier: _readString(json['calculationTier']).isEmpty
          ? null
          : _readString(json['calculationTier']),
      averageWindowDaysUsed: _readNullableInt(json['averageWindowDaysUsed']),
      labelAgeDays: _readNullableInt(json['labelAgeDays']),
      priorAverageKgPerCase: _readNullableDouble(json['priorAverageKgPerCase']),
      driftPercent: _readNullableDouble(json['driftPercent']),
      manualApprovalConfirmed: _readBool(json['manualApprovalConfirmed']),
      approvedKgPerCase: _readNullableDouble(json['approvedKgPerCase']),
      isCaseCountEstimated: _readBool(json['isCaseCountEstimated']),
    );
  }
}

class WarehouseOrderCreateResult {
  const WarehouseOrderCreateResult({
    required this.documentSerie,
    required this.documentOrderNo,
    required this.orderDate,
    required this.deliveryDate,
    required this.inWarehouseNo,
    required this.outWarehouseNo,
    required this.lineCount,
    required this.totalQuantity,
    required this.writeConnectionName,
  });

  final String documentSerie;
  final int documentOrderNo;
  final DateTime? orderDate;
  final DateTime? deliveryDate;
  final int inWarehouseNo;
  final int outWarehouseNo;
  final int lineCount;
  final double totalQuantity;
  final String writeConnectionName;

  String get documentNoLabel => '$documentSerie.$documentOrderNo';

  factory WarehouseOrderCreateResult.fromJson(JsonMap json) {
    return WarehouseOrderCreateResult(
      documentSerie: _readString(json['documentSerie']),
      documentOrderNo: _readInt(json['documentOrderNo']),
      orderDate: _readDate(json['orderDate']),
      deliveryDate: _readDate(json['deliveryDate']),
      inWarehouseNo: _readInt(json['inWarehouseNo']),
      outWarehouseNo: _readInt(json['outWarehouseNo']),
      lineCount: _readInt(json['lineCount']),
      totalQuantity: _readDouble(json['totalQuantity']),
      writeConnectionName: _readString(json['writeConnectionName']),
    );
  }
}

class ProductLookupItem {
  const ProductLookupItem({
    required this.warehouseNo,
    required this.barcode,
    required this.stockCode,
    required this.stockName,
    required this.price,
    required this.unitName,
    this.unitMultiplier = 1,
    this.secondaryUnitName = '',
    this.caseBarcode = '',
    this.modelCode = '',
    this.procurementType = '',
    this.sourceWarehouses = const <ProductSourceWarehouse>[],
    this.hasPurchaseRequirement = false,
    this.isPassive = false,
    this.isDelisted = false,
    this.delistReason = '',
    this.isUsableInOperation = true,
    this.operationDecisionCode = '',
    this.operationDecision = '',
    required this.isOrderBlocked,
  });

  final int warehouseNo;
  final String barcode;
  final String stockCode;
  final String stockName;
  final double price;
  final String unitName;
  final double unitMultiplier;
  final String secondaryUnitName;
  final String caseBarcode;
  final String modelCode;
  final String procurementType;
  final List<ProductSourceWarehouse> sourceWarehouses;
  final bool hasPurchaseRequirement;
  final bool isPassive;
  final bool isDelisted;
  final String delistReason;
  final bool isUsableInOperation;
  final String operationDecisionCode;
  final String operationDecision;
  final bool isOrderBlocked;

  String get displayLabel => '$stockCode - $stockName';

  String get procurementTypeLabel {
    switch (procurementType.trim().toLowerCase()) {
      case 'warehouse':
        return 'Depo Urunu';
      case 'company':
        return 'Firma Urunu';
      case 'mixed':
        return 'Karisik Kaynak';
      case 'unassigned':
        return 'Kaynak Atanmamis';
      default:
        return procurementType.trim();
    }
  }

  List<String> get sourceInformationLabels => <String>[
    if (modelCode.trim().isNotEmpty) 'Model ${modelCode.trim()}',
    for (final warehouse in sourceWarehouses) warehouse.displayLabel,
    if (procurementTypeLabel.isNotEmpty) procurementTypeLabel,
    if (hasPurchaseRequirement) 'Alis Ihtiyaci Var',
  ];

  bool get needsStatusAttention => isPassive || isDelisted;

  String get statusWarningLabel {
    if (isDelisted && isPassive) {
      return 'Pasif / DLS';
    }
    if (isDelisted) {
      return 'DLS';
    }
    if (isPassive) {
      return 'Pasif';
    }
    return '';
  }

  factory ProductLookupItem.fromJson(JsonMap json) {
    return ProductLookupItem(
      warehouseNo: _readInt(json['warehouseNo']),
      barcode: _readString(json['barcode']),
      stockCode: _readString(json['stockCode']),
      stockName: _readString(json['stockName']),
      price: _readDouble(json['price']),
      unitName: _readString(json['unitName']),
      unitMultiplier: _readProductUnitMultiplier(json),
      secondaryUnitName: _readString(json['secondaryUnitName']),
      caseBarcode: _readFirstString(json, const <String>[
        'caseBarcode',
        'packageBarcode',
        'masterBarcode',
      ]),
      modelCode: _readFirstString(json, const <String>[
        'modelCode',
        'productModelCode',
        'stockModelCode',
      ]),
      procurementType: _readString(json['procurementType']),
      sourceWarehouses: _readProductSourceWarehouses(json['sourceWarehouses']),
      hasPurchaseRequirement: _readBool(json['hasPurchaseRequirement']),
      isPassive: _readBool(json['isPassive']),
      isDelisted: _readBool(json['isDelisted']),
      delistReason: _readString(json['delistReason']),
      isUsableInOperation: json.containsKey('isUsableInOperation')
          ? _readBool(json['isUsableInOperation'])
          : true,
      operationDecisionCode: _readString(json['operationDecisionCode']),
      operationDecision: _readString(json['operationDecision']),
      isOrderBlocked: _readBool(json['isOrderBlocked']),
    );
  }

  factory ProductLookupItem.fromBarcodeResolution(
    BarcodeResolutionResult resolution,
  ) {
    return ProductLookupItem(
      warehouseNo: resolution.warehouseNo,
      barcode: resolution.effectiveBarcode,
      stockCode: resolution.stockCode,
      stockName: resolution.stockName,
      price: resolution.salesPrice,
      unitName: resolution.matchedUnitName,
      unitMultiplier: resolution.unitsPerCase > 0
          ? resolution.unitsPerCase
          : resolution.matchedUnitMultiplier,
      secondaryUnitName: resolution.unitsPerCase > 1 ? 'KOLI' : '',
      caseBarcode: resolution.caseBarcode,
      modelCode: resolution.productModelCode,
      procurementType: resolution.procurementType,
      sourceWarehouses: resolution.sourceWarehouses
          .map(
            (warehouse) => ProductSourceWarehouse(
              warehouseNo: warehouse.warehouseNo,
              warehouseName: warehouse.warehouseName,
            ),
          )
          .toList(growable: false),
      hasPurchaseRequirement: resolution.hasPurchaseRequirement ?? false,
      isPassive: resolution.isPassive,
      isDelisted: resolution.isDelisted,
      delistReason: resolution.delistReason,
      isUsableInOperation: resolution.isUsableInOperation,
      operationDecision: resolution.operationDecision,
      isOrderBlocked: resolution.isOrderBlocked,
    );
  }
}

class ProductSourceWarehouse {
  const ProductSourceWarehouse({
    required this.warehouseNo,
    required this.warehouseName,
  });

  final int warehouseNo;
  final String warehouseName;

  String get displayLabel {
    final name = warehouseName.trim();
    if (name.isEmpty) {
      return 'Depo $warehouseNo';
    }
    return '$name $warehouseNo';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'warehouseNo': warehouseNo,
    'warehouseName': warehouseName,
  };

  factory ProductSourceWarehouse.fromJson(JsonMap json) {
    return ProductSourceWarehouse(
      warehouseNo: _readInt(json['warehouseNo']),
      warehouseName: _readString(json['warehouseName']),
    );
  }
}

List<ProductSourceWarehouse> _readProductSourceWarehouses(Object? value) {
  if (value is! List) {
    return const <ProductSourceWarehouse>[];
  }

  return value
      .whereType<Map>()
      .map(
        (item) =>
            ProductSourceWarehouse.fromJson(Map<String, dynamic>.from(item)),
      )
      .toList(growable: false);
}

class WarehouseLookupItem {
  const WarehouseLookupItem({
    required this.warehouseNo,
    required this.warehouseName,
    required this.address,
    required this.district,
    required this.province,
    this.displayName = '',
    this.modelCodes = const <String>[],
    this.modelNames = const <String>[],
  });

  final int warehouseNo;
  final String warehouseName;
  final String address;
  final String district;
  final String province;
  final String displayName;
  final List<String> modelCodes;
  final List<String> modelNames;

  String get displayLabel {
    final normalizedDisplayName = displayName.trim();
    if (normalizedDisplayName.isNotEmpty) {
      return normalizedDisplayName;
    }
    return '$warehouseNo - $warehouseName';
  }

  factory WarehouseLookupItem.fromJson(JsonMap json) {
    return WarehouseLookupItem(
      warehouseNo: _readInt(json['warehouseNo'] ?? json['sourceWarehouseNo']),
      warehouseName: _readString(
        json['warehouseName'] ?? json['sourceWarehouseName'],
      ),
      address: _readString(json['address']),
      district: _readString(json['district']),
      province: _readString(json['province']),
      displayName: _readString(json['displayName']),
      modelCodes: _readStringList(json['modelCodes']),
      modelNames: _readStringList(json['modelNames']),
    );
  }
}

class WarehouseOrderListItem {
  const WarehouseOrderListItem({
    required this.documentKey,
    required this.documentDate,
    required this.documentSerie,
    required this.documentOrderNo,
    required this.documentNumber,
    required this.warehouseNo,
    required this.warehouseName,
    required this.relatedWarehouseNo,
    required this.relatedWarehouseName,
    required this.inWarehouseNo,
    required this.inWarehouseName,
    required this.outWarehouseNo,
    required this.outWarehouseName,
    required this.lineCount,
    required this.totalQuantity,
    required this.totalAmount,
    required this.deliveryDate,
  });

  final String documentKey;
  final DateTime? documentDate;
  final String documentSerie;
  final int documentOrderNo;
  final String documentNumber;
  final int warehouseNo;
  final String warehouseName;
  final int relatedWarehouseNo;
  final String relatedWarehouseName;
  final int inWarehouseNo;
  final String inWarehouseName;
  final int outWarehouseNo;
  final String outWarehouseName;
  final int lineCount;
  final double totalQuantity;
  final double totalAmount;
  final DateTime? deliveryDate;

  String get documentNoLabel => '$documentSerie.$documentOrderNo';

  factory WarehouseOrderListItem.fromJson(JsonMap json) {
    return WarehouseOrderListItem(
      documentKey: _readString(json['documentKey']),
      documentDate: _readDate(json['documentDate']),
      documentSerie: _readString(json['documentSerie']),
      documentOrderNo: _readInt(json['documentOrderNo']),
      documentNumber: _readString(json['documentNumber']),
      warehouseNo: _readInt(json['warehouseNo']),
      warehouseName: _readString(json['warehouseName']),
      relatedWarehouseNo: _readInt(json['relatedWarehouseNo']),
      relatedWarehouseName: _readString(json['relatedWarehouseName']),
      inWarehouseNo: _readInt(json['inWarehouseNo']),
      inWarehouseName: _readString(json['inWarehouseName']),
      outWarehouseNo: _readInt(json['outWarehouseNo']),
      outWarehouseName: _readString(json['outWarehouseName']),
      lineCount: _readInt(json['lineCount']),
      totalQuantity: _readDouble(json['totalQuantity']),
      totalAmount: _readDouble(json['totalAmount']),
      deliveryDate: _readDate(json['deliveryDate']),
    );
  }
}

class WarehouseOrderDetail {
  const WarehouseOrderDetail({required this.header, required this.items});

  final WarehouseOrderDetailHeader header;
  final List<WarehouseOrderDetailItem> items;

  factory WarehouseOrderDetail.fromJson(JsonMap json) {
    return WarehouseOrderDetail(
      header: WarehouseOrderDetailHeader.fromJson(
        json['header'] as JsonMap? ?? <String, dynamic>{},
      ),
      items: (json['items'] as List<dynamic>? ?? const <dynamic>[])
          .map(
            (item) => WarehouseOrderDetailItem.fromJson(
              item as JsonMap? ?? <String, dynamic>{},
            ),
          )
          .toList(growable: false),
    );
  }
}

class WarehouseOrderDetailHeader {
  const WarehouseOrderDetailHeader({
    required this.documentKey,
    required this.documentDate,
    required this.deliveryDate,
    required this.documentSerie,
    required this.documentOrderNo,
    required this.documentNumber,
    required this.warehouseNo,
    required this.warehouseName,
    required this.relatedWarehouseNo,
    required this.relatedWarehouseName,
    required this.inWarehouseNo,
    required this.inWarehouseName,
    required this.outWarehouseNo,
    required this.outWarehouseName,
    required this.lineCount,
    required this.totalQuantity,
    required this.totalDeliveredQuantity,
    required this.totalRemainingQuantity,
    required this.totalAmount,
    required this.isClosed,
  });

  final String documentKey;
  final DateTime? documentDate;
  final DateTime? deliveryDate;
  final String documentSerie;
  final int documentOrderNo;
  final String documentNumber;
  final int warehouseNo;
  final String warehouseName;
  final int relatedWarehouseNo;
  final String relatedWarehouseName;
  final int inWarehouseNo;
  final String inWarehouseName;
  final int outWarehouseNo;
  final String outWarehouseName;
  final int lineCount;
  final double totalQuantity;
  final double totalDeliveredQuantity;
  final double totalRemainingQuantity;
  final double totalAmount;
  final bool isClosed;

  String get documentNoLabel => '$documentSerie.$documentOrderNo';

  factory WarehouseOrderDetailHeader.fromJson(JsonMap json) {
    return WarehouseOrderDetailHeader(
      documentKey: _readString(json['documentKey']),
      documentDate: _readDate(json['documentDate']),
      deliveryDate: _readDate(json['deliveryDate']),
      documentSerie: _readString(json['documentSerie']),
      documentOrderNo: _readInt(json['documentOrderNo']),
      documentNumber: _readString(json['documentNumber']),
      warehouseNo: _readInt(json['warehouseNo']),
      warehouseName: _readString(json['warehouseName']),
      relatedWarehouseNo: _readInt(json['relatedWarehouseNo']),
      relatedWarehouseName: _readString(json['relatedWarehouseName']),
      inWarehouseNo: _readInt(json['inWarehouseNo']),
      inWarehouseName: _readString(json['inWarehouseName']),
      outWarehouseNo: _readInt(json['outWarehouseNo']),
      outWarehouseName: _readString(json['outWarehouseName']),
      lineCount: _readInt(json['lineCount']),
      totalQuantity: _readDouble(json['totalQuantity']),
      totalDeliveredQuantity: _readDouble(json['totalDeliveredQuantity']),
      totalRemainingQuantity: _readDouble(json['totalRemainingQuantity']),
      totalAmount: _readDouble(json['totalAmount']),
      isClosed: _readBool(json['isClosed']),
    );
  }
}

class WarehouseOrderDetailItem {
  const WarehouseOrderDetailItem({
    required this.lineNo,
    required this.stockCode,
    required this.stockName,
    required this.unitName,
    required this.unitPointer,
    required this.quantity,
    required this.deliveredQuantity,
    required this.remainingQuantity,
    required this.unitPrice,
    required this.lineAmount,
    required this.isClosed,
    required this.description,
    required this.packageCode,
    required this.projectCode,
    this.modelCode = '',
    this.barcode = '',
    this.lineGuid = '',
    this.greenGrocerCase,
    this.greenGrocerRequest,
  });

  final int lineNo;
  final String stockCode;
  final String stockName;
  final String unitName;
  final int unitPointer;
  final double quantity;
  final double deliveredQuantity;
  final double remainingQuantity;
  final double unitPrice;
  final double lineAmount;
  final bool isClosed;
  final String description;
  final String packageCode;
  final String projectCode;
  final String modelCode;
  final String barcode;
  final String lineGuid;
  final WarehouseOrderLineGreenGrocerCase? greenGrocerCase;
  final WarehouseOrderLineGreenGrocerRequest? greenGrocerRequest;

  factory WarehouseOrderDetailItem.fromJson(JsonMap json) {
    return WarehouseOrderDetailItem(
      lineNo: _readInt(json['lineNo']),
      stockCode: _readString(json['stockCode']),
      stockName: _readString(json['stockName']),
      unitName: _readString(json['unitName']),
      unitPointer: _readInt(json['unitPointer']),
      quantity: _readDouble(json['quantity']),
      deliveredQuantity: _readDouble(json['deliveredQuantity']),
      remainingQuantity: _readDouble(json['remainingQuantity']),
      unitPrice: _readDouble(json['unitPrice']),
      lineAmount: _readDouble(json['lineAmount']),
      isClosed: _readBool(json['isClosed']),
      description: _readString(json['description']),
      packageCode: _readString(json['packageCode']),
      projectCode: _readString(json['projectCode']),
      modelCode: _readFirstString(json, const <String>[
        'modelCode',
        'productModelCode',
        'stockModelCode',
      ]),
      barcode: _readString(json['barcode']),
      lineGuid: _readString(json['lineGuid']),
      greenGrocerCase: _readGreenGrocerCase(json['greenGrocerCase']),
      greenGrocerRequest: _readGreenGrocerRequest(json['greenGrocerRequest']),
    );
  }
}

class WarehouseOrderLineGreenGrocerRequest {
  const WarehouseOrderLineGreenGrocerRequest({
    required this.mode,
    required this.requestedCaseCount,
    required this.displayUnit,
    required this.isReferenceOnly,
  });

  final String mode;
  final double requestedCaseCount;
  final String displayUnit;
  final bool isReferenceOnly;

  JsonMap toJson() => <String, dynamic>{
    'mode': mode,
    'requestedCaseCount': requestedCaseCount,
    'displayUnit': displayUnit,
    'isReferenceOnly': isReferenceOnly,
  };

  factory WarehouseOrderLineGreenGrocerRequest.fromJson(JsonMap json) =>
      WarehouseOrderLineGreenGrocerRequest(
        mode: _readString(json['mode']),
        requestedCaseCount: _readDouble(json['requestedCaseCount']),
        displayUnit: _readString(json['displayUnit']),
        isReferenceOnly: _readBool(json['isReferenceOnly']),
      );
}

WarehouseOrderLineGreenGrocerCase? _readGreenGrocerCase(Object? value) {
  final map = _readJsonMap(value);
  if (map == null) {
    return null;
  }

  return WarehouseOrderLineGreenGrocerCase.fromJson(map);
}

WarehouseOrderLineGreenGrocerRequest? _readGreenGrocerRequest(Object? value) {
  final map = _readJsonMap(value);
  return map == null
      ? null
      : WarehouseOrderLineGreenGrocerRequest.fromJson(map);
}

bool _readBool(Object? value) {
  if (value is bool) {
    return value;
  }

  final raw = value?.toString().trim().toLowerCase();

  return raw == 'true' || raw == '1';
}

String _toApiDate(DateTime date) {
  final normalized = DateTime(date.year, date.month, date.day);
  final month = normalized.month.toString().padLeft(2, '0');
  final day = normalized.day.toString().padLeft(2, '0');

  return '${normalized.year}-$month-$day';
}

DateTime? _readDate(Object? value) {
  final raw = value?.toString().trim();

  if (raw == null || raw.isEmpty) {
    return null;
  }

  return DateTime.tryParse(raw);
}

double _readDouble(Object? value) {
  if (value is num) {
    return value.toDouble();
  }

  return double.tryParse(value?.toString() ?? '') ?? 0;
}

double _readProductUnitMultiplier(JsonMap json) {
  for (final key in const <String>[
    'unitMultiplier',
    'packageFactor',
    'unitsPerCase',
    'matchedUnitsPerCase',
    'packageQuantity',
    'packageQty',
    'unitPerPackage',
    'unitsInPackage',
    'koliIciAdet',
    'koliIciMiktar',
    'koliMiktari',
  ]) {
    final value = _readDouble(json[key]).abs();
    if (value > 0) {
      return value;
    }
  }

  return 1;
}

double? _readNullableDouble(Object? value) {
  if (value == null) {
    return null;
  }

  if (value is num) {
    return value.toDouble();
  }

  final raw = value.toString().trim();
  if (raw.isEmpty) {
    return null;
  }

  return double.tryParse(raw);
}

int _readInt(Object? value) {
  if (value is num) {
    return value.toInt();
  }

  return int.tryParse(value?.toString() ?? '') ?? 0;
}

int? _readNullableInt(Object? value) {
  if (value == null) {
    return null;
  }

  if (value is num) {
    return value.toInt();
  }

  final raw = value.toString().trim();
  if (raw.isEmpty) {
    return null;
  }

  return int.tryParse(raw);
}

String _readString(Object? value) {
  return value?.toString() ?? '';
}

List<String> _readStringList(Object? value) {
  if (value is! Iterable) {
    return const <String>[];
  }

  return value
      .map((item) => item?.toString().trim() ?? '')
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

String _readFirstString(JsonMap json, List<String> keys) {
  for (final key in keys) {
    final value = _readString(json[key]).trim();
    if (value.isNotEmpty) {
      return value;
    }
  }

  return '';
}

JsonMap? _readJsonMap(Object? value) {
  return switch (value) {
    final JsonMap map => map,
    final Map map => map.map((key, item) => MapEntry(key.toString(), item)),
    _ => null,
  };
}
