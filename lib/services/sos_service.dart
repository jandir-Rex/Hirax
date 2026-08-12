import 'dart:async';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:geolocator/geolocator.dart';
import '../models/sos_model.dart';
import '../utils/constants.dart';

class SosService {
  final FirebaseFirestore _db = FirebaseFirestore.instance;

  Timer? _locationTimer;

  // Última posición guardada — evita writes innecesarios si no se movió
  double? _lastLat;
  double? _lastLng;

  // Umbral mínimo de movimiento para actualizar Firestore (metros)
  static const double _minMovimientoMetros = 5.0;

  // ── Permisos y ubicación ──────────────────────────────────────────────────

  Future<Position?> _obtenerUbicacion() async {
    bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) return null;

    LocationPermission permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied) return null;
    }
    if (permission == LocationPermission.deniedForever) return null;

    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      ).timeout(const Duration(seconds: 10));
    } catch (_) {
      return null;
    }
  }

  // ── Enviar alerta SOS ─────────────────────────────────────────────────────
  // Devuelve el ID del documento creado, o null si falló.

  Future<String?> enviarSos(String uid) async {
    try {
      final position = await _obtenerUbicacion();
      if (position == null) return null;

      final doc = await _db.collection(AppConstants.colSos).add({
        'uid':         uid,
        'lat':         position.latitude,
        'lng':         position.longitude,
        'accuracy':    position.accuracy,       // precisión en metros
        'atendidoPor': '',
        'timestamp':   Timestamp.now(),
      });

      // Guardar posición base para comparación futura
      _lastLat = position.latitude;
      _lastLng = position.longitude;

      return doc.id;
    } catch (_) {
      return null;
    }
  }

  // ── Actualizar ubicación mientras el SOS sigue activo ────────────────────

  void iniciarActualizacionUbicacion(String sosId) {
    _locationTimer?.cancel();

    _locationTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) async {
        final position = await _obtenerUbicacion();
        if (position == null) return;

        // Solo escribir en Firestore si el invidente se movió lo suficiente
        final movio = _lastLat == null ||
            _lastLng == null ||
            Geolocator.distanceBetween(
                  _lastLat!,
                  _lastLng!,
                  position.latitude,
                  position.longitude,
                ) >=
                _minMovimientoMetros;

        if (!movio) return;

        try {
          await _db.collection(AppConstants.colSos).doc(sosId).update({
            'lat':      position.latitude,
            'lng':      position.longitude,
            'accuracy': position.accuracy,
          });
          _lastLat = position.latitude;
          _lastLng = position.longitude;
        } catch (_) {}
      },
    );
  }

  void detenerActualizacionUbicacion() {
    _locationTimer?.cancel();
    _locationTimer = null;
    _lastLat = null;
    _lastLng = null;
  }

  // ── Escuchar alertas SOS sin atender (lista para el cuidador) ────────────

  Stream<List<SosModel>> escucharSos(String invidUid) {
    return _db
        .collection(AppConstants.colSos)
        .where('uid', isEqualTo: invidUid)
        .where('atendidoPor', isEqualTo: '')
        .orderBy('timestamp', descending: true)
        .snapshots()
        .map((snap) => snap.docs
            .map((doc) => SosModel.fromMap(doc.id, doc.data()))
            .toList());
  }

  // ── Escuchar UN documento SOS en tiempo real (para el mapa) ──────────────
  // Filtra actualizaciones donde la posición no cambió más de 2 m,
  // evitando rebuilds del mapa por writes de otros campos.

  Stream<SosModel?> escucharSosDoc(String sosId) {
    SosModel? anterior;

    return _db
        .collection(AppConstants.colSos)
        .doc(sosId)
        .snapshots()
        .map((snap) {
          if (!snap.exists || snap.data() == null) return null;
          return SosModel.fromMap(snap.id, snap.data()!);
        })
        .where((sos) {
          if (sos == null) return true;       // siempre propagar null (doc borrado)
          if (anterior == null) {
            anterior = sos;
            return true;                      // siempre emitir el primero
          }

          final distancia = Geolocator.distanceBetween(
            anterior!.lat, anterior!.lng,
            sos.lat,       sos.lng,
          );

          if (distancia >= 2.0) {             // solo si se movió ≥2 m
            anterior = sos;
            return true;
          }
          return false;
        });
  }

  // ── Marcar SOS como atendido ──────────────────────────────────────────────

  Future<void> atenderSos(String sosId, String cuidadorUid) async {
    await _db.collection(AppConstants.colSos).doc(sosId).update({
      'atendidoPor': cuidadorUid,
    });
  }

  // ── URLs de navegación ────────────────────────────────────────────────────
  // getMapsUrl   → Google Maps (navegación turn-by-turn)
  // getGeoUrl    → geo: URI universal (Waze, Maps.me, OsmAnd, etc.)

  String getMapsUrl(double lat, double lng) {
    return 'https://www.google.com/maps/dir/?api=1'
        '&destination=$lat,$lng'
        '&travelmode=driving';
  }

  /// URI geo: — funciona con cualquier app de navegación instalada.
  /// Usar con [url_launcher] como fallback si Google Maps no está.
  String getGeoUrl(double lat, double lng) {
    return 'geo:$lat,$lng?q=$lat,$lng';
  }

  /// Intenta Google Maps primero; devuelve geo: como fallback.
  /// Úsalo en el botón "Navegar" del mapa:
  ///   final url = _sosService.getBestNavUrl(sos.lat, sos.lng);
  String getBestNavUrl(double lat, double lng) => getMapsUrl(lat, lng);
}