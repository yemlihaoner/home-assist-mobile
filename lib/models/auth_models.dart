class UserModel {
  const UserModel({
    required this.id,
    required this.email,
    required this.displayName,
    required this.hasPassword,
    required this.passkeyCount,
    required this.createdAt,
  });

  final String id;
  final String email;
  final String displayName;
  final bool hasPassword;
  final int passkeyCount;
  final DateTime createdAt;

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'] as String,
      email: json['email'] as String,
      displayName: json['display_name'] as String,
      hasPassword: (json['has_password'] as bool?) ?? true,
      passkeyCount: (json['passkey_count'] as int?) ?? 0,
      createdAt: DateTime.parse(json['created_at'] as String),
    );
  }
}

class AuthSession {
  const AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
    required this.user,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresIn;
  final UserModel user;

  factory AuthSession.fromJson(Map<String, dynamic> json) {
    return AuthSession(
      accessToken: json['access_token'] as String,
      refreshToken: json['refresh_token'] as String,
      expiresIn: (json['expires_in'] as num).toInt(),
      user: UserModel.fromJson(json['user'] as Map<String, dynamic>),
    );
  }
}

class PasskeyOptions {
  const PasskeyOptions({required this.challengeId, required this.options});

  final String challengeId;
  final Map<String, dynamic> options;

  factory PasskeyOptions.fromJson(Map<String, dynamic> json) {
    return PasskeyOptions(
      challengeId: json['challenge_id'] as String,
      options: Map<String, dynamic>.from(json['options'] as Map),
    );
  }
}

class PasskeyCredentialModel {
  const PasskeyCredentialModel({
    required this.id,
    required this.credentialId,
    required this.deviceName,
    required this.transports,
    required this.signCount,
    required this.createdAt,
    required this.lastUsedAt,
  });

  final String id;
  final String credentialId;
  final String? deviceName;
  final List<String> transports;
  final int signCount;
  final DateTime createdAt;
  final DateTime? lastUsedAt;

  factory PasskeyCredentialModel.fromJson(Map<String, dynamic> json) {
    final rawTransports = (json['transports'] as List?) ?? const [];
    return PasskeyCredentialModel(
      id: json['id'] as String,
      credentialId: json['credential_id'] as String,
      deviceName: json['device_name'] as String?,
      transports: rawTransports.map((e) => e.toString()).toList(),
      signCount: (json['sign_count'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.parse(json['created_at'] as String),
      lastUsedAt: json['last_used_at'] != null
          ? DateTime.parse(json['last_used_at'] as String)
          : null,
    );
  }
}
