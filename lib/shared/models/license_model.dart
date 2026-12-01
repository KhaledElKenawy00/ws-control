class LicenseModel {
  LicenseModel({
    required this.id,
    required this.customerId,
    required this.startsAt,
    required this.expiresAt,
    required this.status,
    required this.maxComputers,
    required this.maxWhatsappSlots,
  });
  final String id;
  final String customerId;
  final DateTime startsAt;
  final DateTime expiresAt;
  final String status;
  final int maxComputers;
  final int maxWhatsappSlots;

  factory LicenseModel.fromJson(Map<String, dynamic> j) => LicenseModel(
        id: j['id'] as String,
        customerId: j['customer_id'] as String,
        startsAt: DateTime.parse(j['starts_at'] as String),
        expiresAt: DateTime.parse(j['expires_at'] as String),
        status: j['status'] as String,
        maxComputers: j['max_computers'] as int,
        maxWhatsappSlots: j['max_whatsapp_slots'] as int,
      );
}
