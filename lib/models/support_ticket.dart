class SupportTicket {
  final String id;
  final String userId;
  final String userName;
  final String userRole;
  final String clinicName;
  final String category;
  final String title;
  final String description;
  final String appVersion;
  final String platform;
  final String status;
  final String priority;
  final String adminReply;
  final List<String> tags;
  final String createdAt;
  final String updatedAt;
  final String resolvedAt;

  const SupportTicket({
    required this.id,
    this.userId = '',
    this.userName = '',
    this.userRole = 'owner',
    this.clinicName = '',
    this.category = 'other',
    required this.title,
    required this.description,
    this.appVersion = '',
    this.platform = '',
    this.status = 'open',
    this.priority = 'normal',
    this.adminReply = '',
    this.tags = const [],
    this.createdAt = '',
    this.updatedAt = '',
    this.resolvedAt = '',
  });

  String get categoryLabel {
    switch (category) {
      case 'feature_request':
        return 'Nueva función';
      case 'bug':
        return 'Problema / Bug';
      case 'clinical_workflow':
        return 'Flujo clínico';
      case 'ux':
        return 'Diseño / UX';
      default:
        return 'Otro';
    }
  }

  String get statusLabel {
    switch (status) {
      case 'in_review':
        return 'En revisión';
      case 'resolved':
        return 'Resuelto';
      case 'closed':
        return 'Cerrado';
      default:
        return 'Abierto';
    }
  }

  bool get isResolved => status == 'resolved' || status == 'closed';

  factory SupportTicket.fromJson(Map<String, dynamic> json) {
    return SupportTicket(
      id: json['id']?.toString() ?? '',
      userId: json['userId']?.toString() ?? '',
      userName: json['userName']?.toString() ?? '',
      userRole: json['userRole']?.toString() ?? 'owner',
      clinicName: json['clinicName']?.toString() ?? '',
      category: json['category']?.toString() ?? 'other',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      appVersion: json['appVersion']?.toString() ?? '',
      platform: json['platform']?.toString() ?? '',
      status: json['status']?.toString() ?? 'open',
      priority: json['priority']?.toString() ?? 'normal',
      adminReply: json['adminReply']?.toString() ?? '',
      tags: (json['tags'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      createdAt: json['createdAt']?.toString() ?? '',
      updatedAt: json['updatedAt']?.toString() ?? '',
      resolvedAt: json['resolvedAt']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'userName': userName,
        'userRole': userRole,
        'clinicName': clinicName,
        'category': category,
        'title': title,
        'description': description,
        'appVersion': appVersion,
        'platform': platform,
        'status': status,
        'priority': priority,
        'adminReply': adminReply,
        'tags': tags,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'resolvedAt': resolvedAt,
      };
}
