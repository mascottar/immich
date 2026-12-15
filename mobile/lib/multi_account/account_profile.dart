class AccountProfile {
  final String id;
  final String dbName;
  final String? userId;
  final String name;
  final String email;
  final String serverUrl;
  final String serverEndpoint;
  final bool isSignedIn;
  final DateTime lastUsedAt;

  const AccountProfile({
    required this.id,
    required this.dbName,
    this.userId,
    required this.name,
    required this.email,
    required this.serverUrl,
    required this.serverEndpoint,
    required this.isSignedIn,
    required this.lastUsedAt,
  });

  factory AccountProfile.defaultSlot() => AccountProfile(
    id: 'default',
    dbName: 'immich',
    name: '',
    email: '',
    serverUrl: '',
    serverEndpoint: '',
    isSignedIn: false,
    lastUsedAt: DateTime.now(),
  );

  AccountProfile copyWith({
    String? id,
    String? dbName,
    String? userId,
    String? name,
    String? email,
    String? serverUrl,
    String? serverEndpoint,
    bool? isSignedIn,
    DateTime? lastUsedAt,
  }) {
    return AccountProfile(
      id: id ?? this.id,
      dbName: dbName ?? this.dbName,
      userId: userId ?? this.userId,
      name: name ?? this.name,
      email: email ?? this.email,
      serverUrl: serverUrl ?? this.serverUrl,
      serverEndpoint: serverEndpoint ?? this.serverEndpoint,
      isSignedIn: isSignedIn ?? this.isSignedIn,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'dbName': dbName,
    'userId': userId,
    'name': name,
    'email': email,
    'serverUrl': serverUrl,
    'serverEndpoint': serverEndpoint,
    'isSignedIn': isSignedIn,
    'lastUsedAt': lastUsedAt.toIso8601String(),
  };

  factory AccountProfile.fromJson(Map<String, dynamic> json) {
    return AccountProfile(
      id: (json['id'] as String?) ?? 'default',
      dbName: (json['dbName'] as String?) ?? 'immich',
      userId: json['userId'] as String?,
      name: (json['name'] as String?) ?? '',
      email: (json['email'] as String?) ?? '',
      serverUrl: (json['serverUrl'] as String?) ?? '',
      serverEndpoint: (json['serverEndpoint'] as String?) ?? '',
      isSignedIn: (json['isSignedIn'] as bool?) ?? false,
      lastUsedAt: DateTime.tryParse((json['lastUsedAt'] as String?) ?? '') ?? DateTime.now(),
    );
  }

  String get displayLabel {
    if (name.trim().isNotEmpty) {
      return name.trim();
    }
    if (email.trim().isNotEmpty) {
      return email.trim();
    }
    return 'Immich Account';
  }

  String get shortServerHost {
    final raw = serverUrl.isNotEmpty ? serverUrl : serverEndpoint;
    final uri = Uri.tryParse(raw);
    if (uri != null && uri.host.isNotEmpty) {
      return uri.hasPort ? '${uri.host}:${uri.port}' : uri.host;
    }
    return raw;
  }

  String get initialLetter {
    final label = displayLabel;
    return label.isNotEmpty ? label.substring(0, 1).toUpperCase() : 'I';
  }
}
