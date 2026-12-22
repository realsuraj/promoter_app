class PromoterProfile {
  const PromoterProfile({
    required this.id,
    required this.employeeCode,
    required this.fullName,
    required this.mobile,
    required this.email,
    required this.locationId,
    required this.locationName,
    this.locationCity,
    required this.latitude,
    required this.longitude,
    required this.geofenceRadiusMeters,
    required this.shiftId,
    required this.shiftName,
    required this.shiftStartsAt,
    required this.shiftEndsAt,
    required this.shiftTimezone,
    required this.expectedMinutes,
    required this.graceMinutes,
    required this.trackingAuthorized,
    required this.serverTime,
    required this.trackingAuthorizedUntil,
    this.presenceIntervalMinutes = 15,
    this.locationUploadToken,
    this.coordinateRequestStatus,
    this.profilePhotoUrl,
  });

  final String id;
  final String employeeCode;
  final String fullName;
  final String? mobile;
  final String? email;
  final String? locationId;
  final String? locationName;
  final String? locationCity;
  final double? latitude;
  final double? longitude;
  final double geofenceRadiusMeters;
  final String? shiftId;
  final String? shiftName;
  final String? shiftStartsAt;
  final String? shiftEndsAt;
  final String shiftTimezone;
  final int? expectedMinutes;
  final int? graceMinutes;
  final bool trackingAuthorized;
  final DateTime serverTime;
  final DateTime? trackingAuthorizedUntil;
  final int presenceIntervalMinutes;
  final String? locationUploadToken;
  final String? coordinateRequestStatus;
  final String? profilePhotoUrl;

  bool get hasLocationAndShift =>
      locationId?.trim().isNotEmpty == true &&
      shiftId?.trim().isNotEmpty == true;

  static bool validCoordinates(double? latitude, double? longitude) =>
      latitude != null &&
      longitude != null &&
      latitude.isFinite &&
      longitude.isFinite &&
      latitude.abs() <= 90 &&
      longitude.abs() <= 180;

  bool get hasAssignedKioskCoordinates =>
      locationId?.trim().isNotEmpty == true &&
      validCoordinates(latitude, longitude);

  bool get hasGeofence =>
      validCoordinates(latitude, longitude) &&
      geofenceRadiusMeters.isFinite &&
      geofenceRadiusMeters >= 1 &&
      geofenceRadiusMeters <= 10000;

  Map<String, dynamic> toJson() => {
    'id': id,
    'employeeCode': employeeCode,
    'fullName': fullName,
    'mobile': mobile,
    'email': email,
    'locationId': locationId,
    'locationName': locationName,
    'locationCity': locationCity,
    'latitude': latitude,
    'longitude': longitude,
    'geofenceRadiusMeters': geofenceRadiusMeters,
    'shiftId': shiftId,
    'shiftName': shiftName,
    'shiftStartsAt': shiftStartsAt,
    'shiftEndsAt': shiftEndsAt,
    'shiftTimezone': shiftTimezone,
    'expectedMinutes': expectedMinutes,
    'graceMinutes': graceMinutes,
    'trackingAuthorized': trackingAuthorized,
    'serverTime': serverTime.toIso8601String(),
    'trackingAuthorizedUntil': trackingAuthorizedUntil?.toIso8601String(),
    'presenceIntervalMinutes': presenceIntervalMinutes,
    'coordinateRequestStatus': coordinateRequestStatus,
    'profilePhotoUrl': profilePhotoUrl,
  };

  factory PromoterProfile.fromJson(Map<String, dynamic> json) =>
      PromoterProfile(
        id: json['id'] as String,
        employeeCode: json['employeeCode'] as String? ?? '',
        fullName: json['fullName'] as String? ?? 'Promoter',
        mobile: json['mobile'] as String?,
        email: json['email'] as String?,
        locationId: json['locationId'] as String?,
        locationName: json['locationName'] as String?,
        locationCity: json['locationCity'] as String?,
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
        geofenceRadiusMeters:
            (json['geofenceRadiusMeters'] as num?)?.toDouble() ?? 10,
        shiftId: json['shiftId'] as String?,
        shiftName: json['shiftName'] as String?,
        shiftStartsAt: json['shiftStartsAt'] as String?,
        shiftEndsAt: json['shiftEndsAt'] as String?,
        shiftTimezone: json['shiftTimezone'] as String? ?? 'Asia/Kolkata',
        expectedMinutes: (json['expectedMinutes'] as num?)?.toInt(),
        graceMinutes: (json['graceMinutes'] as num?)?.toInt(),
        trackingAuthorized: json['trackingAuthorized'] as bool? ?? false,
        serverTime:
            DateTime.tryParse(json['serverTime'] as String? ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
        trackingAuthorizedUntil:
            _date(json['trackingAuthorizedUntil'])?.toUtc(),
        presenceIntervalMinutes:
            const [1, 5, 10, 15, 30].contains(json['presenceIntervalMinutes'])
                ? (json['presenceIntervalMinutes'] as num).toInt()
                : 15,
        locationUploadToken: json['locationUploadToken'] as String?,
        coordinateRequestStatus: json['coordinateRequestStatus'] as String?,
        profilePhotoUrl: json['profilePhotoUrl'] as String?,
      );
}

class PromoterPhoto {
  PromoterPhoto.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      url = json['imageUrl'] as String,
      kind = json['kind'] as String?,
      uploadedAt = DateTime.parse(json['uploadedAt'] as String);

  final String id;
  final String url;
  final String? kind;
  final DateTime uploadedAt;

  bool get isProfile => kind == 'PROFILE';

  String get label => switch (kind) {
    'PROFILE' => 'Profile photo',
    'ISSUE' => 'Issue report',
    'PUNCH_IN' => 'Attendance photo',
    _ => 'Work photo',
  };
}

class AttendanceSnapshot {
  const AttendanceSnapshot({
    required this.dailyStatus,
    required this.presenceStatus,
    required this.firstArrival,
    required this.lastDeparture,
    required this.shiftStart,
    required this.shiftEnd,
    required this.verifiedSeconds,
    required this.achievementPercent,
    required this.locationId,
    required this.expectedMinutes,
    this.sampleCount = 0,
    this.workDate,
    this.firstPunchInAt,
  });

  final String dailyStatus;
  final String presenceStatus;
  final DateTime? firstArrival;
  final DateTime? lastDeparture;
  final DateTime? shiftStart;
  final DateTime? shiftEnd;
  final int verifiedSeconds;
  final double achievementPercent;
  final String? locationId;
  final int? expectedMinutes;
  final int sampleCount;
  final String? workDate;
  final DateTime? firstPunchInAt;

  DateTime? get lastVerification => lastDeparture ?? firstArrival;

  factory AttendanceSnapshot.fromJson(Map<String, dynamic> json) =>
      AttendanceSnapshot(
        dailyStatus: json['dailyStatus'] as String? ?? 'PENDING_REVIEW',
        presenceStatus: json['presenceStatus'] as String? ?? 'NOT_STARTED',
        firstArrival: _date(json['firstArrival']),
        lastDeparture: _date(json['lastDeparture']),
        shiftStart: _date(json['shiftStart']),
        shiftEnd: _date(json['shiftEnd']),
        verifiedSeconds: (json['verifiedSeconds'] as num?)?.toInt() ?? 0,
        achievementPercent:
            (json['achievementPercent'] as num?)?.toDouble() ?? 0,
        locationId: json['locationId'] as String?,
        expectedMinutes: (json['expectedMinutes'] as num?)?.toInt(),
        sampleCount: (json['sampleCount'] as num?)?.toInt() ?? 0,
        workDate: json['date'] as String?,
        firstPunchInAt: _date(json['firstPunchInAt']),
      );
}

class AttendanceHistoryDay {
  const AttendanceHistoryDay({
    required this.date,
    required this.dailyStatus,
    required this.presenceStatus,
    required this.verifiedSeconds,
    required this.expectedMinutes,
    required this.achievementPercent,
    required this.firstArrival,
    required this.lastDeparture,
  });

  final DateTime date;
  final String dailyStatus;
  final String presenceStatus;
  final int verifiedSeconds;
  final int expectedMinutes;
  final double achievementPercent;
  final DateTime? firstArrival;
  final DateTime? lastDeparture;

  factory AttendanceHistoryDay.fromJson(Map<String, dynamic> json) =>
      AttendanceHistoryDay(
        date: DateTime.parse(json['date'] as String),
        dailyStatus: json['dailyStatus'] as String? ?? 'PENDING_REVIEW',
        presenceStatus: json['presenceStatus'] as String? ?? 'NOT_STARTED',
        verifiedSeconds: (json['verifiedSeconds'] as num?)?.toInt() ?? 0,
        expectedMinutes: (json['expectedMinutes'] as num?)?.toInt() ?? 0,
        achievementPercent:
            (json['achievementPercent'] as num?)?.toDouble() ?? 0,
        firstArrival: _date(json['firstArrival']),
        lastDeparture: _date(json['lastDeparture']),
      );
}

class SaleHistoryItem {
  const SaleHistoryItem({
    this.productId,
    required this.productName,
    required this.sku,
    required this.quantity,
    required this.unitPrice,
    required this.totalAmount,
    this.children = const [],
  });

  final String? productId;
  final String productName;
  final String sku;
  final int quantity;
  final double unitPrice;
  final double totalAmount;
  final List<Map<String, Object>> children;

  factory SaleHistoryItem.fromJson(Map<String, dynamic> json) =>
      SaleHistoryItem(
        productId: json['productId']?.toString(),
        productName: json['productName'] as String? ?? 'Product',
        sku: json['sku'] as String? ?? '',
        quantity: (json['quantity'] as num?)?.toInt() ?? 0,
        unitPrice: (json['unitPrice'] as num?)?.toDouble() ?? 0,
        totalAmount: (json['totalAmount'] as num?)?.toDouble() ?? 0,
        children:
            (json['children'] as List? ?? const [])
                .map((child) => Map<String, Object>.from(child as Map))
                .toList(),
      );
}

class SaleHistory {
  const SaleHistory({
    required this.transactionId,
    required this.createdAt,
    required this.totalAmount,
    required this.status,
    required this.items,
  });

  final String transactionId;
  final DateTime createdAt;
  final double totalAmount;
  final String status;
  final List<SaleHistoryItem> items;

  factory SaleHistory.fromJson(Map<String, dynamic> json) => SaleHistory(
    transactionId: json['transactionId'] as String,
    createdAt: DateTime.parse(json['createdAt'] as String).toLocal(),
    totalAmount: (json['totalAmount'] as num?)?.toDouble() ?? 0,
    status: json['status'] as String? ?? 'CONFIRMED',
    items: (json['items'] as List<dynamic>? ?? const [])
        .map((item) => SaleHistoryItem.fromJson(item as Map<String, dynamic>))
        .toList(growable: false),
  );
}

class PromoterTarget {
  const PromoterTarget({
    required this.targetType,
    required this.scopeType,
    required this.periodType,
    required this.periodStart,
    required this.periodEnd,
    required this.targetValue,
    required this.actualValue,
    required this.achievementPercent,
  });

  final String targetType;
  final String scopeType;
  final String periodType;
  final DateTime periodStart;
  final DateTime periodEnd;
  final double targetValue;
  final double actualValue;
  final double achievementPercent;

  factory PromoterTarget.fromJson(Map<String, dynamic> json) => PromoterTarget(
    targetType: json['targetType'] as String,
    scopeType: json['scopeType'] as String,
    periodType: json['periodType'] as String,
    periodStart: DateTime.parse(json['periodStart'] as String),
    periodEnd: DateTime.parse(json['periodEnd'] as String),
    targetValue: (json['targetValue'] as num).toDouble(),
    actualValue: (json['actualValue'] as num).toDouble(),
    achievementPercent: (json['achievementPercent'] as num).toDouble(),
  );
}

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;
