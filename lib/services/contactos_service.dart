// lib/services/contactos_service.dart
//
// ContactosService — Singleton
// Busca un contacto de la agenda del celular por nombre (con tolerancia
// a acentos/mayúsculas, porque el STT no siempre transcribe "mamá" con
// tilde) y devuelve su número para llamar directo — el usuario invidente
// no puede tocar un botón de "llamar" en un dialer que no ve.

import 'package:flutter_contacts/flutter_contacts.dart';

class ContactoEncontrado {
  final String nombre;
  final String numero;
  ContactoEncontrado({required this.nombre, required this.numero});
}

class ContactosService {
  static final ContactosService _instance = ContactosService._internal();
  factory ContactosService() => _instance;
  ContactosService._internal();

  Future<bool> tienePermiso() async {
    final status =
        await FlutterContacts.permissions.request(PermissionType.readWrite);
    return status == PermissionStatus.granted;
  }

  String _normalizar(String t) => t
      .toLowerCase()
      .trim()
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u')
      .replaceAll('ñ', 'n');

  /// Busca el primer contacto cuyo nombre coincida (parcial, sin acentos)
  /// con [nombreBuscado] y devuelve su nombre real + primer número.
  /// Devuelve null si no hay permiso o no se encontró nada.
  Future<ContactoEncontrado?> buscarPorNombre(String nombreBuscado) async {
    final ok = await tienePermiso();
    if (!ok) return null;

    final nombreNorm = _normalizar(nombreBuscado);
    if (nombreNorm.isEmpty) return null;

    // Liviano: solo trae id + nombre de todos los contactos.
    final todos = await FlutterContacts.getAll();

    final candidatos = todos.where((c) {
      final display = _normalizar(c.displayName ?? '');
      return display.isNotEmpty &&
          (display.contains(nombreNorm) || nombreNorm.contains(display));
    }).toList();

    if (candidatos.isEmpty) return null;

    // Pedimos los datos completos (incluye teléfonos) solo del elegido.
    final id = candidatos.first.id;
    if (id == null) return null;

    final completo = await FlutterContacts.get(id, properties: ContactProperties.all);

    if (completo == null || completo.phones.isEmpty) return null;

    return ContactoEncontrado(
      nombre: completo.displayName ?? nombreBuscado,
      numero: completo.phones.first.number,
    );
  }
}