class UserModel {
  final String uid;
  final String nombre;
  final String email;
  final String rol; // 'invidente' | 'cuidador' | 'familiar'
  final String codigoVinculacion;
  final List<Map<String, dynamic>> cuidadores;
  final String invidenteref;
  final String fcmToken;

  UserModel({
    required this.uid,
    required this.nombre,
    required this.email,
    required this.rol,
    this.codigoVinculacion = '',
    this.cuidadores = const [],
    this.invidenteref = '',
    this.fcmToken = '',
  });

  factory UserModel.fromMap(String uid, Map<String, dynamic> data) {
    return UserModel(
      uid: uid,
      nombre: data['nombre'] ?? '',
      email: data['email'] ?? '',
      rol: data['rol'] ?? '',
      codigoVinculacion: data['codigoVinculacion'] ?? '',
      cuidadores: List<Map<String, dynamic>>.from(data['cuidadores'] ?? []),
      invidenteref: data['invidenteref'] ?? '',
      fcmToken: data['fcmToken'] ?? '',
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'nombre': nombre,
      'email': email,
      'rol': rol,
      'codigoVinculacion': codigoVinculacion,
      'cuidadores': cuidadores,
      'invidenteref': invidenteref,
      'fcmToken': fcmToken,
    };
  }
}
