import '../core/json_safe.dart';

class User {
  final String id;
  final String email;
  final String firstName;
  final String lastName;
  final String? phone;
  final String? profilePicture;
  final String? profilePictureUrl; // Added missing property
  final bool isEmailVerified;
  final Map<String, dynamic>? financialGoals;
  final DateTime? createdAt;

  User({
    required this.id,
    required this.email,
    required this.firstName,
    required this.lastName,
    this.phone,
    this.profilePicture,
    this.profilePictureUrl, // Added to constructor
    required this.isEmailVerified,
    this.financialGoals,
    required this.createdAt,
  });

  // Full name getter
  String get fullName => '$firstName $lastName';

  // Factory constructor to create a User from json data
  factory User.fromJson(Map<String, dynamic> json) {
    return User(
      id: jStr(json['id']),
      email: jStr(json['email']),
      firstName: jStr(json['firstName']),
      lastName: jStr(json['lastName']),
      phone: jStrOrNull(json['phone']),
      profilePicture: jStrOrNull(json['profilePicture']),
      profilePictureUrl: jStrOrNull(json['profilePictureUrl']),
      isEmailVerified: json['isEmailVerified'] == true,
      financialGoals: jObj(json['financialGoals']),
      createdAt: json['createdAt'] != null ? jDate(json['createdAt']) : DateTime.now(),
    );
  }

  // Convert User to json data
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'email': email,
      'firstName': firstName,
      'lastName': lastName,
      'phone': phone,
      'profilePicture': profilePicture,
      'profilePictureUrl': profilePictureUrl, // Add to toJson
      'isEmailVerified': isEmailVerified,
      'financialGoals': financialGoals,
      'createdAt': createdAt?.toIso8601String(),
    };
  }

  // Create a copy of User with some updated fields
  User copyWith({
    String? id,
    String? email,
    String? firstName,
    String? lastName,
    String? phone,
    String? profilePicture,
    String? profilePictureUrl, // Add to copyWith
    bool? isEmailVerified,
    Map<String, dynamic>? financialGoals,
    DateTime? createdAt,
  }) {
    return User(
      id: id ?? this.id,
      email: email ?? this.email,
      firstName: firstName ?? this.firstName,
      lastName: lastName ?? this.lastName,
      phone: phone ?? this.phone,
      profilePicture: profilePicture ?? this.profilePicture,
      profilePictureUrl:
          profilePictureUrl ?? this.profilePictureUrl, // Add to return
      isEmailVerified: isEmailVerified ?? this.isEmailVerified,
      financialGoals: financialGoals ?? this.financialGoals,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
