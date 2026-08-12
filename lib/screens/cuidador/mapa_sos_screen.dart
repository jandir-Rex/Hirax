import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'package:geolocator/geolocator.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:intl/intl.dart';
import '../../models/sos_model.dart';
import '../../services/sos_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Datos de ruta devueltos por OSRM
// ─────────────────────────────────────────────────────────────────────────────
class _RouteInfo {
  final List<LatLng> puntos;
  final double distanciaKm;
  final int minutosETA;

  const _RouteInfo({
    required this.puntos,
    required this.distanciaKm,
    required this.minutosETA,
  });
}

// ─────────────────────────────────────────────────────────────────────────────
// Screen principal
// ─────────────────────────────────────────────────────────────────────────────
class MapaSosScreen extends StatefulWidget {
  final SosModel sos;
  const MapaSosScreen({super.key, required this.sos});

  @override
  State<MapaSosScreen> createState() => _MapaSosScreenState();
}

class _MapaSosScreenState extends State<MapaSosScreen> {
  final _sosService    = SosService();
  final _mapController = MapController();

  // Ubicación del cuidador
  LatLng? _miPosicion;
  StreamSubscription<Position>? _gpsSub;

  // Ruta OSRM
  _RouteInfo? _ruta;
  bool _cargandoRuta = false;
  Timer? _rutaTimer;          // refresca la ruta cada 10 s
  bool _primerCentrado = false;

  // Centrar mapa en ambos puntos vs. solo seguir al invidente
  bool _vistaGeneral = true;

  @override
  void initState() {
    super.initState();
    _iniciarGps();
  }

  @override
  void dispose() {
    _gpsSub?.cancel();
    _rutaTimer?.cancel();
    super.dispose();
  }

  // ── GPS del cuidador ──────────────────────────────────────────────────────

  Future<void> _iniciarGps() async {
    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.deniedForever) return;

    // Posición inicial rápida
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(accuracy: LocationAccuracy.high),
    );
    if (!mounted) return;
    setState(() => _miPosicion = LatLng(pos.latitude, pos.longitude));
    _calcularRuta();

    // Stream de actualizaciones
    _gpsSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 10,        // solo si se mueve ≥10 m
      ),
    ).listen((p) {
      if (!mounted) return;
      setState(() => _miPosicion = LatLng(p.latitude, p.longitude));
    });

    // Refrescar ruta cada 10 s
    _rutaTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_miPosicion != null) _calcularRuta();
    });
  }

  // ── OSRM: calcular ruta a pie ─────────────────────────────────────────────

  Future<void> _calcularRuta() async {
    final origen = _miPosicion;
    if (origen == null) return;

    // Usamos la última posición conocida del SOS (vendrá del stream también)
    final destino = LatLng(widget.sos.lat, widget.sos.lng);

    if (mounted) setState(() => _cargandoRuta = true);

    try {
      // OSRM public API — driving (más preciso en calles)
      final url = Uri.parse(
        'https://router.project-osrm.org/route/v1/driving/'
        '${origen.longitude},${origen.latitude};'
        '${destino.longitude},${destino.latitude}'
        '?overview=full&geometries=geojson',
      );

      final resp = await http.get(url).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) throw Exception('OSRM error ${resp.statusCode}');

      final json       = jsonDecode(resp.body) as Map<String, dynamic>;
      final routes     = json['routes'] as List;
      if (routes.isEmpty) throw Exception('Sin rutas');

      final route      = routes[0] as Map<String, dynamic>;
      final distM      = (route['distance'] as num).toDouble();   // metros
      final durS       = (route['duration'] as num).toDouble();   // segundos
      final coords     = (route['geometry']['coordinates'] as List)
          .map((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
          .toList();

      if (!mounted) return;
      setState(() {
        _ruta = _RouteInfo(
          puntos:       coords,
          distanciaKm:  distM / 1000,
          minutosETA:   (durS / 60).ceil(),
        );
        _cargandoRuta = false;
      });

      // Primera vez → centrar mapa para ver ambos puntos
      if (!_primerCentrado && _vistaGeneral) {
        _primerCentrado = true;
        _centrarEnAmbos(origen, destino);
      }
    } catch (e) {
      if (mounted) setState(() => _cargandoRuta = false);
      debugPrint('[OSRM] Error: $e');
    }
  }

  /// Ajusta el zoom para que entren los dos marcadores con padding
  void _centrarEnAmbos(LatLng a, LatLng b) {
    final bounds = LatLngBounds.fromPoints([a, b]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        _mapController.fitCamera(
          CameraFit.bounds(
            bounds: bounds,
            padding: const EdgeInsets.all(70),
          ),
        );
      } catch (_) {}
    });
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text(
          'Alerta SOS — En vivo',
          style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
        ),
        actions: [
          // Botón: vista general / seguir invidente
          IconButton(
            tooltip: _vistaGeneral ? 'Seguir al invidente' : 'Vista general',
            icon: Icon(
              _vistaGeneral ? Icons.my_location : Icons.zoom_out_map,
              color: Colors.white70,
            ),
            onPressed: () => setState(() => _vistaGeneral = !_vistaGeneral),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Row(
              children: [
                _PulsingDot(),
                const SizedBox(width: 6),
                const Text('EN VIVO',
                    style: TextStyle(
                        color: Colors.red,
                        fontSize: 12,
                        fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        ],
      ),
      body: StreamBuilder<SosModel?>(
        stream: _sosService.escucharSosDoc(widget.sos.id),
        initialData: widget.sos,
        builder: (context, snap) {
          final sos   = snap.data ?? widget.sos;
          final destino = LatLng(sos.lat, sos.lng);

          // Auto-mover cámara si está en modo "seguir invidente"
          if (_primerCentrado && !_vistaGeneral) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              try {
                _mapController.move(destino, _mapController.camera.zoom);
              } catch (_) {}
            });
          }

          return Column(
            children: [
              // ── Mapa ────────────────────────────────────────────────────
              Expanded(
                child: FlutterMap(
                  mapController: _mapController,
                  options: MapOptions(
                    initialCenter: destino,
                    initialZoom: 15,
                    onMapReady: () {},
                  ),
                  children: [
                    // Tiles OSM
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: 'com.hirax.baston',
                    ),

                    // Polilínea de ruta
                    if (_ruta != null)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points:       _ruta!.puntos,
                            color:        const Color(0xFF1E88E5),
                            strokeWidth:  5,
                            borderColor:  const Color(0xFF0D47A1),
                            borderStrokeWidth: 1.5,
                          ),
                        ],
                      ),

                    // Marcador: invidente (SOS)
                    MarkerLayer(
                      markers: [
                        _markerInvidente(destino),
                        if (_miPosicion != null)
                          _markerCuidador(_miPosicion!),
                      ],
                    ),

                    // Círculo de precisión del invidente
                    CircleLayer(
                      circles: [
                        CircleMarker(
                          point:              destino,
                          radius:             20,
                          useRadiusInMeter:   true,
                          color:              Colors.red.withOpacity(0.12),
                          borderColor:        Colors.red.withOpacity(0.4),
                          borderStrokeWidth:  1.5,
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // ── Panel inferior ───────────────────────────────────────────
              _buildPanel(sos),
            ],
          );
        },
      ),
    );
  }

  // ── Marcadores ────────────────────────────────────────────────────────────

  Marker _markerInvidente(LatLng punto) => Marker(
        point:  punto,
        width:  60,
        height: 72,
        child:  Column(
          children: [
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(
                color:  Colors.red,
                shape:  BoxShape.circle,
                border: Border.all(color: Colors.white, width: 3),
                boxShadow: [
                  BoxShadow(
                    color:       Colors.red.withOpacity(0.5),
                    blurRadius:  12,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: const Icon(Icons.person_pin, color: Colors.white, size: 24),
            ),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                color:        Colors.red,
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text('SOS',
                  style: TextStyle(
                      color: Colors.white, fontSize: 10,
                      fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );

  Marker _markerCuidador(LatLng punto) => Marker(
        point:  punto,
        width:  48,
        height: 48,
        child:  Container(
          decoration: BoxDecoration(
            color:  const Color(0xFF1E88E5),
            shape:  BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: [
              BoxShadow(
                color:       const Color(0xFF1E88E5).withOpacity(0.4),
                blurRadius:  10,
                spreadRadius: 2,
              ),
            ],
          ),
          child: const Icon(Icons.directions_walk,
              color: Colors.white, size: 22),
        ),
      );

  // ── Panel inferior ────────────────────────────────────────────────────────

  Widget _buildPanel(SosModel sos) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      color: const Color(0xFF0F0F0F),
      child: Column(
        children: [
          // ── Tarjeta ETA ─────────────────────────────────────────────────
          if (_ruta != null) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color:        const Color(0xFF1E88E5).withOpacity(0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF1E88E5).withOpacity(0.4)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.route, color: Color(0xFF1E88E5), size: 22),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${_ruta!.minutosETA} min  ·  '
                        '${_ruta!.distanciaKm.toStringAsFixed(1)} km',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold),
                      ),
                      const Text('Tiempo estimado de llegada',
                          style: TextStyle(color: Colors.grey, fontSize: 11)),
                    ],
                  ),
                  const Spacer(),
                  if (_cargandoRuta)
                    const SizedBox(
                      width: 16, height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Color(0xFF1E88E5)),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ] else if (_cargandoRuta) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color:        const Color(0xFF1A1A1A),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 16, height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Color(0xFF1E88E5)),
                  ),
                  SizedBox(width: 10),
                  Text('Calculando ruta…',
                      style: TextStyle(color: Colors.grey, fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],

          // ── Info SOS ─────────────────────────────────────────────────────
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color:        Colors.red.withOpacity(0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.red.shade800),
            ),
            child: Row(
              children: [
                const Icon(Icons.sos, color: Colors.red, size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('EMERGENCIA ACTIVA',
                          style: TextStyle(
                              color: Colors.red,
                              fontWeight: FontWeight.bold,
                              fontSize: 13)),
                      const SizedBox(height: 2),
                      Text(
                        DateFormat('dd/MM/yyyy HH:mm').format(sos.timestamp),
                        style: const TextStyle(color: Colors.grey, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(sos.lat.toStringAsFixed(5),
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 11)),
                    Text(sos.lng.toStringAsFixed(5),
                        style: const TextStyle(
                            color: Colors.white60, fontSize: 11)),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // ── Botones ───────────────────────────────────────────────────────
          Row(
            children: [
              // Navegar con Google Maps
              Expanded(
                child: SizedBox(
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      final url = _sosService.getMapsUrl(sos.lat, sos.lng);
                      final uri = Uri.parse(url);
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(uri,
                            mode: LaunchMode.externalApplication);
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1E88E5),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.navigation,
                        color: Colors.white, size: 20),
                    label: const Text('Navegar',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold)),
                  ),
                ),
              ),

              const SizedBox(width: 12),

              // Marcar como atendido
              Expanded(
                child: SizedBox(
                  height: 50,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final uid =
                          FirebaseAuth.instance.currentUser?.uid ?? '';
                      await _sosService.atenderSos(sos.id, uid);
                      if (context.mounted) Navigator.pop(context);
                    },
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.green),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.check_circle_outline,
                        color: Colors.green, size: 20),
                    label: const Text('Atendido',
                        style: TextStyle(
                            color: Colors.green,
                            fontWeight: FontWeight.bold)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Punto rojo pulsante "EN VIVO"
// ─────────────────────────────────────────────────────────────────────────────
class _PulsingDot extends StatefulWidget {
  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync:    this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.4, end: 1.0).animate(_ctrl);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _anim,
      child: Container(
        width: 8, height: 8,
        decoration: const BoxDecoration(
            color: Colors.red, shape: BoxShape.circle),
      ),
    );
  }
}