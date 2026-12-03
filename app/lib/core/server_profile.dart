enum Role { viewer, operator }

/// A paired server. [token] is a secret: it lives only in secure storage.
class ServerProfile {
  const ServerProfile({
    required this.id,
    required this.name,
    required this.url,
    required this.fingerprint,
    required this.role,
    required this.token,
  });

  factory ServerProfile.fromJson(Map<String, dynamic> json) => ServerProfile(
    id: json['id'] as String,
    name: json['name'] as String,
    url: Uri.parse(json['url'] as String),
    fingerprint: json['fingerprint'] as String,
    role: Role.values.byName(json['role'] as String),
    token: json['token'] as String,
  );

  /// The device id the server gave this phone.
  final String id;
  final String name;
  final Uri url;
  final String fingerprint;
  final Role role;
  final String token;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url.toString(),
    'fingerprint': fingerprint,
    'role': role.name,
    'token': token,
  };
}
