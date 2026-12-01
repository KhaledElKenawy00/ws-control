class CustomerModel {
  CustomerModel({required this.id, required this.fullName, this.companyName, this.status = 'active'});
  final String id;
  final String fullName;
  final String? companyName;
  final String status;

  factory CustomerModel.fromJson(Map<String, dynamic> j) => CustomerModel(
        id: j['id'] as String,
        fullName: j['full_name'] as String,
        companyName: j['company_name'] as String?,
        status: (j['status'] as String?) ?? 'active',
      );
}
