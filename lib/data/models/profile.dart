class Profile {
  const Profile({required this.email, required this.displayName, required this.avatarUrl});

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(
        email: j['email'] as String?,
        displayName: j['display_name'] as String?,
        avatarUrl: j['avatar_url'] as String?,
      );

  final String? email;
  final String? displayName;
  final String? avatarUrl;
}
