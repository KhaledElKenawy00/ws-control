class SlotModel {
  SlotModel({
    required this.id,
    required this.licenseId,
    required this.slotNumber,
    required this.displayName,
    required this.isEnabled,
    required this.browserProfileId,
  });
  final String id;
  final String licenseId;
  final int slotNumber;
  final String displayName;
  final bool isEnabled;
  final String browserProfileId;

  factory SlotModel.fromJson(Map<String, dynamic> j) => SlotModel(
        id: j['id'] as String,
        licenseId: j['license_id'] as String,
        slotNumber: j['slot_number'] as int,
        displayName: j['display_name'] as String,
        isEnabled: j['is_enabled'] as bool,
        browserProfileId: j['browser_profile_id'] as String,
      );
}
