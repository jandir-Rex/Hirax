import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../services/auth_service.dart';
import '../../services/sos_service.dart';
import '../../models/user_model.dart';
import '../../models/sos_model.dart';
import '../../utils/constants.dart';
import '../auth/login_screen.dart';
import 'vincular_screen.dart';
import 'grabar_mensaje_screen.dart';
import 'mapa_sos_screen.dart';
import 'enviar_wifi_screen.dart';
import 'configurar_nfc_screen.dart';

class CuidadorHome extends StatefulWidget {
  const CuidadorHome({super.key});

  @override
  State<CuidadorHome> createState() => _CuidadorHomeState();
}

class _CuidadorHomeState extends State<CuidadorHome>
    with WidgetsBindingObserver {
  final _auth = AuthService();
  final _sos  = SosService();

  UserModel? _user;
  UserModel? _invidente;

  // Stream de alertas SOS activas
  StreamSubscription<List<SosModel>>? _sosSub;
  List<SosModel> _alertasActivas = [];

  // Evitar abrir el diálogo dos veces por la misma alerta
  final Set<String> _alertasNotificadas = {};
  bool _dialogoAbierto = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _cargarDatos();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sosSub?.cancel();
    super.dispose();
  }

  // Re-suscribir si la app vuelve al foreground
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _invidente != null) {
      _suscribirSos(_invidente!.uid);
    }
  }

  // ── Carga inicial ─────────────────────────────────────────────────────────

  Future<void> _cargarDatos() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    final user = await _auth.getUser(uid);
    if (!mounted) return;
    setState(() => _user = user);

    if (user?.invidenteref.isNotEmpty == true) {
      final inv = await _auth.getUser(user!.invidenteref);
      if (!mounted) return;
      setState(() => _invidente = inv);
      _suscribirSos(inv!.uid);
    }
  }

  // ── Suscripción SOS ───────────────────────────────────────────────────────

  void _suscribirSos(String invidUid) {
    _sosSub?.cancel();
    _sosSub = _sos.escucharSos(invidUid).listen((alertas) {
      if (!mounted) return;
      setState(() => _alertasActivas = alertas);

      for (final alerta in alertas) {
        if (!_alertasNotificadas.contains(alerta.id)) {
          _alertasNotificadas.add(alerta.id);
          _mostrarDialogoSos(alerta);
          break;
        }
      }
    });
  }

  // ── Diálogo SOS automático ────────────────────────────────────────────────

  Future<void> _mostrarDialogoSos(SosModel alerta) async {
    if (_dialogoAbierto || !mounted) return;
    _dialogoAbierto = true;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Colors.red, width: 2),
        ),
        title: const Row(
          children: [
            Icon(Icons.sos, color: Colors.red, size: 28),
            SizedBox(width: 10),
            Text('¡ALERTA SOS!',
                style: TextStyle(
                    color: Colors.red, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${_invidente?.nombre ?? 'El invidente'} necesita tu ayuda ahora.\n\n'
              '¿Quieres ver su ubicación en tiempo real?',
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 12),
            // Precisión GPS
            Row(
              children: [
                const Icon(Icons.gps_fixed, color: Colors.grey, size: 14),
                const SizedBox(width: 6),
                Text(
                  'Precisión GPS: ±${alerta.accuracy.toStringAsFixed(0)} m',
                  style: const TextStyle(color: Colors.grey, fontSize: 12),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              _dialogoAbierto = false;
              Navigator.pop(context);
            },
            child: const Text('Después',
                style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton.icon(
            onPressed: () {
              _dialogoAbierto = false;
              Navigator.pop(context);
              _abrirMapa(alerta);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10)),
            ),
            icon: const Icon(Icons.map, color: Colors.white),
            label: const Text('Ver mapa',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    _dialogoAbierto = false;
  }

  // ── Navegar al mapa ───────────────────────────────────────────────────────

  void _abrirMapa(SosModel alerta) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MapaSosScreen(sos: alerta)),
    );
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Column(
                  children: [
                    _tarjetaInvidente(),
                    const SizedBox(height: 16),
                    if (_alertasActivas.isNotEmpty) _bannerSos(),
                    if (_alertasActivas.isNotEmpty) const SizedBox(height: 16),
                    _gridAcciones(),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hola, ${_user?.nombre ?? ''}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                _user?.rol == AppConstants.rolCuidador
                    ? 'Cuidador principal'
                    : 'Familiar',
                style: const TextStyle(
                    color: Color(0xFF1E88E5), fontSize: 13),
              ),
            ],
          ),
          const Spacer(),
          if (_alertasActivas.isNotEmpty)
            GestureDetector(
              onTap: () => _abrirMapa(_alertasActivas.first),
              child: Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.red,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '${_alertasActivas.length} SOS',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ),
          IconButton(
            onPressed: () async {
              _sosSub?.cancel();
              await _auth.logout();
              if (!mounted) return;
              Navigator.pushReplacement(context,
                  MaterialPageRoute(builder: (_) => const LoginScreen()));
            },
            icon: const Icon(Icons.logout, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  // ── Banner SOS pulsante ───────────────────────────────────────────────────

  Widget _bannerSos() {
    final alerta = _alertasActivas.first;
    return _PulsingBanner(
      onTap: () => _abrirMapa(alerta),
      nombre:   _invidente?.nombre ?? 'El invidente',
      cantidad: _alertasActivas.length,
      accuracy: alerta.accuracy,
    );
  }

  // ── Tarjeta invidente ─────────────────────────────────────────────────────

  Widget _tarjetaInvidente() {
    if (_invidente == null) {
      return GestureDetector(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const VincularScreen()),
        ).then((_) => _cargarDatos()),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1A1A),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: const Color(0xFF1E88E5).withOpacity(0.4),
            ),
          ),
          child: const Column(
            children: [
              Icon(Icons.link, color: Color(0xFF1E88E5), size: 32),
              SizedBox(height: 8),
              Text('Vincular con invidente',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.bold)),
              SizedBox(height: 4),
              Text('Ingresa el código o escanea el QR',
                  style: TextStyle(color: Colors.grey, fontSize: 13)),
            ],
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade800),
      ),
      child: Row(
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: const Color(0xFF1E88E5).withOpacity(0.2),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.accessibility_new,
                color: Color(0xFF1E88E5), size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_invidente!.nombre,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold)),
                const Text('Persona a tu cuidado',
                    style: TextStyle(color: Colors.grey, fontSize: 12)),
              ],
            ),
          ),
          // Badge de alertas activas en la tarjeta
          if (_alertasActivas.isNotEmpty)
            GestureDetector(
              onTap: () => _abrirMapa(_alertasActivas.first),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.red.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade700),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.sos, color: Colors.red, size: 14),
                    SizedBox(width: 4),
                    Text('SOS',
                        style: TextStyle(
                            color: Colors.red,
                            fontSize: 12,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            )
          else
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.green.withOpacity(0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text('Activo',
                  style: TextStyle(color: Colors.green, fontSize: 12)),
            ),
        ],
      ),
    );
  }

  // ── Grid de acciones ──────────────────────────────────────────────────────

  Widget _gridAcciones() {
    final acciones = [
      {
        'icono': Icons.mic,
        'label': 'Enviar mensaje de voz',
        'color': const Color(0xFF1E88E5),
        'onTap': () {
          if (_invidente != null) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => GrabarMensajeScreen(
                  deUid:   _user!.uid,
                  paraUid: _invidente!.uid,
                ),
              ),
            );
          } else {
            _snack('Primero vincula con un invidente');
          }
        },
      },
      {
        'icono': Icons.map,
        'label': 'Ver ubicación',
        'color': Colors.green,
        'onTap': () {
          if (_alertasActivas.isNotEmpty) {
            _abrirMapa(_alertasActivas.first);
          } else {
            _snack('No hay alertas SOS activas en este momento');
          }
        },
      },
      {
        'icono': Icons.qr_code_scanner,
        'label': 'Escanear QR',
        'color': Colors.orange,
        'onTap': () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const VincularScreen()),
        ).then((_) => _cargarDatos()),
      },
      {
        'icono': Icons.swap_horiz,
        'label': 'Transferir rol',
        'color': Colors.purple,
        'onTap': () =>
            _snack('Función disponible si hay 2 cuidadores'),
      },
      // ── NUEVO: Enviar credenciales WiFi al bastón (vía escaneo QR) ────────
      {
        'icono': Icons.wifi,
        'label': 'Enviar WiFi al bastón',
        'color': Colors.teal,
        'onTap': () {
          if (_invidente != null) {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const EnviarWifiScreen()),
            );
          } else {
            _snack('Primero vincula con un invidente');
          }
        },
      },
      // ── NUEVO: Configurar tag NFC ──────────────────────────────────────────
      {
        'icono': Icons.nfc,
        'label': 'Configurar tag NFC',
        'color': Colors.indigo,
        'onTap': () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ConfigurarNfcScreen()),
        ),
      },
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount:    2,
        crossAxisSpacing:  12,
        mainAxisSpacing:   12,
        childAspectRatio:  1.3,
      ),
      itemCount: acciones.length,
      itemBuilder: (_, i) {
        final a = acciones[i];
        final esVerUbicacion = i == 1;
        final tieneAlerta =
            esVerUbicacion && _alertasActivas.isNotEmpty;

        return GestureDetector(
          onTap: a['onTap'] as VoidCallback,
          child: Container(
            decoration: BoxDecoration(
              color: tieneAlerta
                  ? Colors.green.withOpacity(0.12)
                  : const Color(0xFF1A1A1A),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: tieneAlerta
                    ? Colors.green.shade700
                    : Colors.grey.shade800,
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(a['icono'] as IconData,
                    color: a['color'] as Color, size: 32),
                const SizedBox(height: 8),
                Text(
                  a['label'] as String,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 12),
                ),
                if (tieneAlerta) ...[
                  const SizedBox(height: 4),
                  // Mostrar ETA si hay ruta calculada
                  const Text('EN VIVO',
                      style: TextStyle(
                          color: Colors.green,
                          fontSize: 10,
                          fontWeight: FontWeight.bold)),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Helper snackbar ───────────────────────────────────────────────────────

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: const Color(0xFF1A1A1A),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}

// ── Banner SOS pulsante ───────────────────────────────────────────────────────

class _PulsingBanner extends StatefulWidget {
  final VoidCallback onTap;
  final String nombre;
  final int cantidad;
  final double accuracy;

  const _PulsingBanner({
    required this.onTap,
    required this.nombre,
    required this.cantidad,
    required this.accuracy,
  });

  @override
  State<_PulsingBanner> createState() => _PulsingBannerState();
}

class _PulsingBannerState extends State<_PulsingBanner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync:    this,
      duration: const Duration(milliseconds: 800),
    )..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.6, end: 1.0).animate(_ctrl);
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
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.red.withOpacity(0.15),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.red.shade700, width: 2),
          ),
          child: Row(
            children: [
              const Icon(Icons.sos, color: Colors.red, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('¡ALERTA SOS!',
                        style: TextStyle(
                            color: Colors.red,
                            fontSize: 16,
                            fontWeight: FontWeight.bold)),
                    Text(
                      '${widget.nombre} necesita ayuda · Toca para ver el mapa',
                      style: const TextStyle(
                          color: Colors.white, fontSize: 12),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.gps_fixed,
                            color: Colors.grey, size: 11),
                        const SizedBox(width: 4),
                        Text(
                          'Precisión ±${widget.accuracy.toStringAsFixed(0)} m',
                          style: const TextStyle(
                              color: Colors.grey, fontSize: 11),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios,
                  color: Colors.red, size: 16),
            ],
          ),
        ),
      ),
    );
  }
}