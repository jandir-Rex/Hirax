import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:uuid/uuid.dart';
import '../models/user_model.dart';
import '../utils/constants.dart';


class AuthService {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  User? get currentUser => _auth.currentUser;

  Stream<User?> get authStateChanges => _auth.authStateChanges();

  // Generar código de vinculación único de 6 caracteres
  String _generarCodigo() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final uuid = const Uuid().v4().replaceAll('-', '');
    return uuid.substring(0, 6).toUpperCase();
  }

  // Registro de nuevo usuario
  Future<UserModel?> registrar({
    required String nombre,
    required String email,
    required String password,
    required String rol,
  }) async {
    try {
      final cred = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );

      final uid = cred.user!.uid;
      final codigo = rol == AppConstants.rolInvidente ? _generarCodigo() : '';

      final user = UserModel(
        uid: uid,
        nombre: nombre,
        email: email,
        rol: rol,
        codigoVinculacion: codigo,
      );

      await _db
          .collection(AppConstants.colUsers)
          .doc(uid)
          .set(user.toMap());

      return user;
    } catch (e) {
      rethrow;
    }
  }

  // Login
  Future<UserModel?> login({
    required String email,
    required String password,
  }) async {
    try {
      final cred = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      return await getUser(cred.user!.uid);
    } catch (e) {
      rethrow;
    }
  }

  // Obtener datos del usuario desde Firestore
  Future<UserModel?> getUser(String uid) async {
    try {
      final doc = await _db
          .collection(AppConstants.colUsers)
          .doc(uid)
          .get();
      if (doc.exists) {
        return UserModel.fromMap(uid, doc.data()!);
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  // Vincular cuidador con invidente usando código
  Future<String?> vincularConCodigo(String codigo, String cuidadorUid) async {
    try {
      // Buscar invidente con ese código
      final query = await _db
          .collection(AppConstants.colUsers)
          .where('codigoVinculacion', isEqualTo: codigo.toUpperCase())
          .where('rol', isEqualTo: AppConstants.rolInvidente)
          .limit(1)
          .get();

      if (query.docs.isEmpty) {
        return 'Código no encontrado';
      }

      final invidDoc = query.docs.first;
      final invidUid = invidDoc.id;
      final cuidadores = List<Map<String, dynamic>>.from(
        invidDoc.data()['cuidadores'] ?? [],
      );

      // Verificar límite de cuidadores
      if (cuidadores.length >= AppConstants.maxCuidadores) {
        return 'Este invidente ya tiene el máximo de cuidadores';
      }

      // Verificar que no esté ya vinculado
      final yaVinculado = cuidadores.any((c) => c['uid'] == cuidadorUid);
      if (yaVinculado) return 'Ya estás vinculado con este invidente';

      // Obtener datos del cuidador
      final cuidadorDoc = await _db
          .collection(AppConstants.colUsers)
          .doc(cuidadorUid)
          .get();
      final nombreCuidador = cuidadorDoc.data()?['nombre'] ?? '';

      // Agregar cuidador al invidente
      final nuevoCuidador = {
        'uid': cuidadorUid,
        'nombre': nombreCuidador,
        'prioridad': cuidadores.length + 1,
        'activo': true,
      };
      cuidadores.add(nuevoCuidador);

      await _db.collection(AppConstants.colUsers).doc(invidUid).update({
        'cuidadores': cuidadores,
      });

      // Guardar referencia al invidente en el cuidador
      await _db.collection(AppConstants.colUsers).doc(cuidadorUid).update({
        'invidenteref': invidUid,
      });

      return null; // null = éxito
    } catch (e) {
      return 'Error al vincular: $e';
    }
  }

  // Transferir rol principal de cuidador
  Future<void> transferirRolPrincipal(
    String invidUid,
    String nuevoUidPrincipal,
  ) async {
    final doc = await _db
        .collection(AppConstants.colUsers)
        .doc(invidUid)
        .get();
    final cuidadores = List<Map<String, dynamic>>.from(
      doc.data()?['cuidadores'] ?? [],
    );

    for (var c in cuidadores) {
      if (c['uid'] == nuevoUidPrincipal) {
        c['prioridad'] = 1;
      } else {
        c['prioridad'] = 2;
      }
    }

    cuidadores.sort((a, b) => a['prioridad'].compareTo(b['prioridad']));

    await _db.collection(AppConstants.colUsers).doc(invidUid).update({
      'cuidadores': cuidadores,
    });
  }

  // Logout
  Future<void> logout() async {
    await _auth.signOut();
  }

  // Actualizar FCM token
  Future<void> updateFcmToken(String uid, String token) async {
    await _db.collection(AppConstants.colUsers).doc(uid).update({
      'fcmToken': token,
    });
  }
}
