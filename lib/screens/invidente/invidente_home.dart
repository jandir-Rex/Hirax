import 'dart:async';
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../services/openai_service.dart';
import '../../services/auth_service.dart';
import '../../services/tts_service.dart';
import '../../services/stt_service.dart';
import '../../services/sos_service.dart';
import '../../services/mensaje_service.dart';
import '../../services/baston_service.dart';
import '../../services/camara_service.dart';
import '../../services/wifi_vinculacion_service.dart';
import '../../models/user_model.dart';
import '../../models/wifi_config_model.dart';
import '../auth/login_screen.dart';
import 'qr_screen.dart';
import 'mensajes_invidente_screen.dart';
import '../../services/baston_ble_service.dart';
import '../../services/nfc_service.dart';
import '../../services/contactos_service.dart';
import 'package:flutter_phone_direct_caller/flutter_phone_direct_caller.dart';

class InvidenteHome extends StatefulWidget {
  const InvidenteHome({super.key});

  @override
  State<InvidenteHome> createState() => _InvidenteHomeState();
}

class _InvidenteHomeState extends State<InvidenteHome> {
  final _auth     = AuthService();
  final _tts      = TtsService();
  final _stt      = SttService();
  final _sos      = SosService();
  final _mensajes = MensajeService();
  final _openai   = OpenAiService();
  final _baston   = BastonService();
  final _camara   = CamaraService();
  final _wifiService = WifiVinculacionService();
  final _bastonBle = BastonBleService();
  final _nfc = NfcService();
  final _contactos = ContactosService();

  final _audioPlayer = AudioPlayer();

  UserModel? _user;
  bool _enviandoSos   = false;
  bool _loopIniciado  = false;
  String _estadoVoz    = 'Iniciando…';
  String _ultimoComando = '';

  final Set<String> _mensajesProcesados = {};
  final Set<String> _wifiProcesadas = {};
  StreamSubscription? _mensajesSub;
  StreamSubscription? _wifiSub;
  StreamSubscription<ModoConexion>? _bastonModoSub;

  // ── Cola compartida de anuncios TTS (bienvenida + mensajes + wifi + bastón) ─
  // Todo lo que hable por TTS de forma "espontánea" (no disparado por un
  // comando de voz directo del usuario) pasa por acá, para que nunca se
  // solapen dos pausarParaTts()/reanudarTrasTts() al mismo tiempo. Eso era
  // lo que causaba que el saludo se perdiera y que el micrófono no se
  // reactivara después de reproducir un mensaje pendiente.
  final List<Future<void> Function()> _colaAnuncios = [];
  bool _procesandoCola = false;

  @override
  void initState() {
    super.initState();
    _arrancar();
    _escucharMensajesNuevos();
    _escucharCredencialesWifi();
  }

  @override
  void dispose() {
    _mensajesSub?.cancel();
    _wifiSub?.cancel();
    _bastonModoSub?.cancel();
    _nfc.detenerEscuchaContinua();
    _audioPlayer.dispose();
    _stt.detenerLoop();
    _sos.detenerActualizacionUbicacion();
    _tts.dispose();
    super.dispose();
  }

  // ── Arranque ───────────────────────────────────────────────────────────────

  Future<void> _arrancar() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    print('▶ [UID] Usuario logueado: $uid');
    if (uid == null) return;

    final permiso = await Permission.microphone.request();
    if (!permiso.isGranted) {
      if (!mounted) return;
      setState(() => _estadoVoz = 'Permiso de micrófono denegado.');
      await _tts.hablar('Necesito permiso de micrófono para funcionar.');
      return;
    }

    final permisoCamara = await Permission.camera.request();
    if (!permisoCamara.isGranted) {
      await _tts.hablar('Necesito permiso de cámara para describir el entorno.');
    }

    final user = await _auth.getUser(uid);
    if (!mounted) return;
    setState(() => _user = user);

    // Iniciar conexión con el bastón en segundo plano
    _baston.init();

    // ── "Bastón listo para interacción" ─────────────────────────────────────
    // Se dispara cada vez que el bastón pasa de desconectado a operativo
    // (MQTT o WiFi local) — sin importar qué disparó la reconexión (voz,
    // NFC, o que simplemente ya tenía WiFi guardado y conectó solo).
    // Esto es DISTINTO de "Bastón conectado" (que se dice apenas el link
    // BLE está listo, mucho antes de que el WiFi/MQTT funcionen).
    _bastonModoSub = _baston.modoStream.listen((modo) {
      if (modo != ModoConexion.desconectado) {
        _encolarAnuncio(() async {
          await _stt.pausarParaTts();
          await _tts.hablar('Bastón listo para interacción.');
          await _stt.reanudarTrasTts();
        });
      }
    });

    // Disparador NFC — tocar el mango del bastón con el celular reintenta
    // el envío de credenciales guardadas por BLE.
    _nfc.iniciarEscuchaContinua(
      onDisparo: () {
        _intentarConectarBastonPorBle();
      },
    );

    // ── Saludo de bienvenida — ahora pasa por la cola compartida ────────────
    // Si en este mismo instante llega un mensaje pendiente o una credencial
    // WiFi (listeners ya activos desde initState), se encolará detrás de
    // este anuncio y se reproducirá justo después, nunca al mismo tiempo.
    await _encolarAnuncio(() async {
      await _stt.pausarParaTts();
      await _tts.anunciarBienvenida(user?.nombre ?? '');
      await _stt.reanudarTrasTts();
    });

    if (!mounted) return;

    _stt.iniciarLoopContinuo(
      onComando: (texto) async {
        if (!mounted) return;
        setState(() {
          _estadoVoz    = 'Escuché: "$texto"';
          _ultimoComando = '';
        });
        final resultado = _stt.interpretarComando(texto);
        await _ejecutarComando(resultado);
        if (!mounted) return;
        setState(() => _estadoVoz = 'Hirax escuchando…');
      },
    );

    if (!mounted) return;
    setState(() {
      _loopIniciado = true;
      _estadoVoz    = 'Hirax escuchando…';
    });
  }

  // ── Cola compartida de anuncios (bienvenida + mensajes + wifi + bastón) ────

  Future<void> _encolarAnuncio(Future<void> Function() anuncio) async {
    _colaAnuncios.add(anuncio);
    if (_procesandoCola) return; // ya hay un procesador corriendo, se sumó a la fila
    _procesandoCola = true;
    while (_colaAnuncios.isNotEmpty) {
      final siguiente = _colaAnuncios.removeAt(0);
      try {
        await siguiente();
      } catch (e) {
        print('▶ [COLA] Error procesando anuncio: $e');
        // Aseguramos que el STT quede reanudado aunque un anuncio falle,
        // para que el micrófono nunca se quede "colgado" en pausa.
        await _stt.reanudarTrasTts();
      }
    }
    _procesandoCola = false;
  }

  // ── Mensajes nuevos ────────────────────────────────────────────────────────

  void _escucharMensajesNuevos() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    _mensajesSub = _mensajes.escucharMensajes(uid).listen(
      (lista) {
        if (!mounted) return;

        final nuevos = lista
            .where((m) => !_mensajesProcesados.contains(m.id))
            .toList();

        if (nuevos.isEmpty) return;

        for (final msg in nuevos) {
          _mensajesProcesados.add(msg.id);
          _encolarAnuncio(() async {
            if (!mounted) return;
            await _mensajes.marcarLeido(msg.id);

            final remitente = await _auth.getUser(msg.de);
            if (!mounted) return;

            await _stt.pausarParaTts();
            await _tts.anunciarMensaje(remitente?.nombre ?? 'tu cuidador');
            await Future.delayed(const Duration(milliseconds: 600));

            try {
              await _audioPlayer.stop();
              await _audioPlayer.play(UrlSource(msg.url));
              print('▶ [MENSAJES] Reproduciendo audio: ${msg.url}');

              await _audioPlayer.onPlayerComplete.first;
              print('▶ [MENSAJES] Audio completado');
            } catch (e) {
              print('▶ [MENSAJES] Error reproduciendo audio: $e');
            }

            await _stt.reanudarTrasTts();
            await Future.delayed(const Duration(milliseconds: 300));
          });
        }
      },
      onError: (e) => print('▶ [MENSAJES] Stream error: $e'),
    );
  }

  // ── Credenciales WiFi nuevas (enviadas por el cuidador) ────────────────────

  void _escucharCredencialesWifi() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    _wifiSub = _wifiService.escucharCredencialesPendientes(uid).listen(
      (lista) {
        if (!mounted) return;

        final nuevas = lista
            .where((c) => !_wifiProcesadas.contains(c.id))
            .toList();

        if (nuevas.isEmpty) return;

        for (final cred in nuevas) {
          _wifiProcesadas.add(cred.id);
          _encolarAnuncio(() async {
            await _stt.pausarParaTts();
            await _tts.hablar(
              '${cred.deNombre} envió credenciales, '
              'credenciales recibidas correctamente.',
            );

            try {
              await _wifiService.guardarLocalYMarcar(cred, 'enviado_ble');
              await _intentarConectarBastonPorBle();
            } catch (e) {
              print('▶ [WIFI] Error guardando credencial: $e');
            }

            await _stt.reanudarTrasTts();
          });
        }
      },
      onError: (e) => print('▶ [WIFI] Stream error: $e'),
    );
  }

  // ── Conexión del bastón por BLE con las credenciales guardadas ────────────

  Future<void> _intentarConectarBastonPorBle() async {
    final creds = await _wifiService.credencialesGuardadasLocal();
    if (creds == null) return;

    final enviado = await _bastonBle.enviarCredenciales(
      ssid: creds['ssid']!,
      pass: creds['pass']!,
      // Inmediato — el link BLE ya está listo (el bastón está cerca y
      // enlazado), independiente de si el WiFi/MQTT llegan a funcionar.
      onConectadoBle: () {
        _encolarAnuncio(() async {
          await _stt.pausarParaTts();
          await _tts.hablar('Bastón conectado.');
          await _stt.reanudarTrasTts();
        });
      },
      // "Bastón listo para interacción" ya NO se dice acá — se dice
      // cuando _bastonModoSub detecta que MQTT/WiFi realmente conectó.
      // Este callback queda solo como log/diagnóstico.
      onConectadoWifi: () {
        print('▶ [BLE] El ESP32 confirmó WiFi conectado (señal BLE).');
      },
    );

    if (!enviado) print('▶ [BLE] No se encontró el bastón cerca.');
  }

  // ── Ejecución de comandos ──────────────────────────────────────────────────

  Future<void> _ejecutarComando(ResultadoComando resultado) async {
    if (!mounted) return;
    setState(() => _ultimoComando = resultado.comando.name);

    await _stt.pausarParaTts();

    switch (resultado.comando) {

      case ComandoHirax.decirHora:
        final ahora  = DateTime.now();
        final hora12 = ahora.hour > 12
            ? ahora.hour - 12
            : ahora.hour == 0 ? 12 : ahora.hour;
        final minutos = ahora.minute.toString().padLeft(2, '0');
        final periodo = ahora.hour < 12
            ? 'de la mañana'
            : ahora.hour < 19 ? 'de la tarde' : 'de la noche';
        await _tts.hablar('Son las $hora12 con $minutos $periodo.');
        break;

      case ComandoHirax.decirFecha:
        final ahora  = DateTime.now();
        final diaSem = _nombreDia(ahora.weekday);
        final mes    = _nombreMes(ahora.month);
        await _tts.hablar(
            'Hoy es $diaSem ${ahora.day} de $mes de ${ahora.year}.');
        break;

      case ComandoHirax.decirBateria:
        final texto = await _stt.obtenerEstadoBateria();
        await _tts.hablar(texto);
        break;

      case ComandoHirax.decirNombre:
        await _tts.hablar(
            'Tu nombre registrado es ${_user?.nombre ?? 'desconocido'}.');
        break;

      // ── QR — el STT se queda pausado; QrScreen reanuda al salir ──────────
      case ComandoHirax.mostrarQr:
        if (_user == null) {
          await _tts.hablar('Cargando datos, espera.');
          break;
        }
        await _tts.hablar('Mostrando tu código QR.');
        if (!mounted) { await _stt.reanudarTrasTts(); return; }
        await Navigator.push(context,
            MaterialPageRoute(builder: (_) => QrScreen(user: _user!)));
        // Al volver de QrScreen (botón atrás / pop), recién reanudamos.
        if (!mounted) return;
        await _stt.reanudarTrasTts();
        return;

      case ComandoHirax.decirCodigo:
        final codigo = _user?.codigoVinculacion ?? '';
        if (codigo.isEmpty) {
          await _tts.hablar('No tienes código de vinculación asignado aún.');
        } else {
          await _tts.hablar(
              'Tu código de vinculación es: ${codigo.split('').join(', ')}.');
        }
        break;

      // ── Mensajes — mismo criterio: STT pausado hasta volver ──────────────
      case ComandoHirax.irMensajes:
        if (_user == null) {
          await _tts.hablar('Cargando datos, espera.');
          break;
        }
        await _tts.hablar('Abriendo tus mensajes.');
        if (!mounted) { await _stt.reanudarTrasTts(); return; }
        await Navigator.push(context, MaterialPageRoute(
            builder: (_) => MensajesInvidenteScreen(uid: _user!.uid)));
        if (!mounted) return;
        await _stt.reanudarTrasTts();
        return;

      case ComandoHirax.irInicio:
        await _tts.hablar('Ya estás en la pantalla principal.');
        break;

      case ComandoHirax.llamarCuidador:
        await _tts.hablar('Marcando a tu cuidador.');
        await _abrirMarcador('');
        break;

      case ComandoHirax.llamarContacto:
        final nombre = resultado.payload ?? '';
        await _llamarContactoPorNombre(nombre);
        break;

      case ComandoHirax.enviarSos:
        await _stt.reanudarTrasTts();
        await _enviarSos(desdePausa: false);
        return;

      // ── VISIÓN — bastón si conectado, celular si no ──────────────────────

      case ComandoHirax.describirEntorno:
        await _ejecutarVision(
          mensajeEspera: 'Analizando lo que hay frente a ti, un momento.',
          accion: (img, dist) =>
              _openai.describirEntorno(imagenJpeg: img, distanciaMetros: dist),
        );
        return;

      case ComandoHirax.describirObjeto:
        await _ejecutarVision(
          mensajeEspera: 'Identificando el objeto, un momento.',
          accion: (img, _) => _openai.describirObjeto(imagenJpeg: img),
        );
        return;

      case ComandoHirax.leerTexto:
        await _ejecutarVision(
          mensajeEspera: 'Leyendo el texto, un momento.',
          accion: (img, _) => _openai.leerTexto(imagenJpeg: img),
        );
        return;

      case ComandoHirax.encontrarBaston:
        if (!_baston.conectado) {
          await _tts.hablar('El bastón no está conectado.');
          break;
        }
        await _tts.hablar('Buscando el bastón.');
        final exito = await _baston.encontrar();
        await _tts.hablar(exito
            ? 'El bastón está pitando. Sigue el sonido.'
            : 'No pude contactar al bastón. '
              'Asegúrate de estar en la misma red WiFi.');
        await _stt.reanudarTrasTts();
        return;

      case ComandoHirax.activarDescanso:
        if (!_baston.conectado) {
          await _tts.hablar('El bastón no está conectado.');
          break;
        }
        await _tts.hablar('Bastón en modo descanso. El sensor y los motores quedan en pausa.');
        await _baston.activarDescanso();
        break;

      case ComandoHirax.desactivarDescanso:
        if (!_baston.conectado) {
          await _tts.hablar('El bastón no está conectado.');
          break;
        }
        await _tts.hablar('Bastón reactivado. El sensor vuelve a funcionar.');
        await _baston.desactivarDescanso();
        break;

      case ComandoHirax.pedirAyuda:
        await _tts.hablar(SttService.textoAyuda);
        break;

      case ComandoHirax.desconocido:
        await _tts.hablar(
          'No entendí el comando. '
          'Di Hirax ayuda para escuchar los comandos disponibles.',
        );
        break;
    }

    await _stt.reanudarTrasTts();
  }

  // ── Visión unificada: bastón si conectado, celular si no ─────────────────

  Future<void> _ejecutarVision({
    required String mensajeEspera,
    required Future<String> Function(Uint8List imagen, double? distancia) accion,
  }) async {
    await _stt.pausarParaTts();

    Uint8List? imagen;
    double? distancia;

    if (_baston.conectado) {
      print('[VISION] Usando cámara del bastón (${_baston.modo.name})');
      distancia = await _baston.obtenerDistanciaMetros();
      imagen    = await _baston.tomarFoto();

      if (imagen == null) {
        print('[VISION] Bastón conectado pero foto falló → fallback celular');
        await _tts.hablar(
          'No pude obtener imagen del bastón. Usaré la cámara del celular.',
        );
        await _cuentaRegresivaFoto();
        imagen = await _camara.tomarFoto();
      }
    } else {
      print('[VISION] Bastón no conectado → cámara del celular');
      await _tts.hablar('Bastón no conectado. Usaré la cámara del celular.');
      await _cuentaRegresivaFoto();
      imagen = await _camara.tomarFoto();
    }

    if (imagen == null) {
      await _tts.hablar(
        'No pude acceder a ninguna cámara. '
        'Verifica que el bastón o el permiso de cámara estén disponibles.',
      );
      await _stt.reanudarTrasTts();
      return;
    }

    // El mensaje de "espera" (analizando/identificando/leyendo) se dice
    // recién acá, ya con la imagen en mano — así no queda raro el orden
    // cuando hubo cuenta regresiva de por medio.
    await _tts.hablar(mensajeEspera);

    try {
      final descripcion = await accion(imagen, distancia);
      await _tts.hablar(descripcion);
    } catch (e) {
      print('[VISION] Error: $e');
      await _tts.hablar('Ocurrió un error al analizar la imagen.');
    }

    await _stt.reanudarTrasTts();
  }

  // Cuenta regresiva hablada antes de usar la cámara del celular — le da
  // al usuario un par de segundos reales para apuntar el teléfono, ya
  // que no puede ver una vista previa como lo haría alguien con visión.
  Future<void> _cuentaRegresivaFoto() async {
    await _tts.hablar('Apunta el celular hacia el frente. Foto en tres.');
    await _tts.hablar('Dos.');
    await _tts.hablar('Uno.');
  }

  // ── SOS ───────────────────────────────────────────────────────────────────

  Future<void> _enviarSos({bool desdePausa = true}) async {
    if (_user == null) return;
    if (mounted) setState(() => _enviandoSos = true);
    if (desdePausa) await _stt.pausarParaTts();
    await _tts.hablar('Enviando alerta de emergencia. Un momento.');
    final sosId = await _sos.enviarSos(_user!.uid);
    if (sosId != null) {
      _sos.iniciarActualizacionUbicacion(sosId);
      await _tts.hablar(
          'Alerta enviada. Tu cuidador fue notificado con tu ubicación.');
    } else {
      await _tts.hablar(
          'No se pudo enviar la alerta. Verifica tu GPS.');
    }
    if (desdePausa) await _stt.reanudarTrasTts();
    if (mounted) setState(() => _enviandoSos = false);
  }

  // ── Llamadas ──────────────────────────────────────────────────────────────

  Future<void> _abrirMarcador(String numero) async {
    final uri = numero.isEmpty ? Uri.parse('tel:') : Uri.parse('tel:$numero');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      await _tts.hablar('No se pudo abrir el marcador telefónico.');
    }
  }

  // Busca el contacto por nombre en la agenda del celular y llama directo
  // — el usuario invidente no puede tocar el botón "Llamar" de un dialer
  // que abre pero no ve, así que la app tiene que marcar por él.
  Future<void> _llamarContactoPorNombre(String nombre) async {
    await _tts.hablar('Buscando a $nombre en tus contactos.');

    final tienePermiso = await _contactos.tienePermiso();
    if (!tienePermiso) {
      await _tts.hablar(
        'No tengo permiso para acceder a tus contactos. '
        'Actívalo en los ajustes de la app.',
      );
      return;
    }

    final encontrado = await _contactos.buscarPorNombre(nombre);
    if (encontrado == null) {
      await _tts.hablar(
        'No encontré un contacto llamado $nombre. '
        'Revisa que esté guardado en tu agenda.',
      );
      return;
    }

    await _tts.hablar('Llamando a ${encontrado.nombre}.');
    await FlutterPhoneDirectCaller.callNumber(encontrado.numero);
  }

  // ── Utilidades fecha ──────────────────────────────────────────────────────

  String _nombreMes(int m) => const [
    '', 'enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio',
    'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre',
  ][m];

  String _nombreDia(int d) => const [
    '', 'lunes', 'martes', 'miércoles', 'jueves',
    'viernes', 'sábado', 'domingo',
  ][d];

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      body: SafeArea(
        child: Column(
          children: [
            _buildHeader(),
            Expanded(child: _buildEstadoVoz()),
            _buildAcciones(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hola, ${_user?.nombre ?? ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white, fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const Text('Modo invidente activo',
                    style: TextStyle(color: Color(0xFF1E88E5), fontSize: 13)),
              ],
            ),
          ),
          if (_ultimoComando.isNotEmpty)
            Container(
              constraints: const BoxConstraints(maxWidth: 110),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFF1E88E5).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _ultimoComando,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF1E88E5), fontSize: 10),
              ),
            ),
          IconButton(
            onPressed: () async {
              _mensajesSub?.cancel();
              _wifiSub?.cancel();
              _bastonModoSub?.cancel();
              _nfc.detenerEscuchaContinua();
              _stt.detenerLoop();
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

  // ── FIX overflow: SingleChildScrollView evita el error de 101px cuando
  //    el espacio vertical disponible se reduce (ej. teclado abierto) ───────
  Widget _buildEstadoVoz() {
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              width: 170, height: 170,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _loopIniciado
                    ? const Color(0xFF1E88E5).withValues(alpha: 0.12)
                    : const Color(0xFF1A1A1A),
                border: Border.all(
                  color: _loopIniciado
                      ? const Color(0xFF1E88E5)
                      : Colors.grey.shade700,
                  width: 3,
                ),
                boxShadow: _loopIniciado
                    ? [BoxShadow(
                        color: const Color(0xFF1E88E5).withValues(alpha: 0.25),
                        blurRadius: 30, spreadRadius: 8,
                      )]
                    : [],
              ),
              child: const Icon(Icons.hearing,
                  color: Color(0xFF1E88E5), size: 68),
            ),
            const SizedBox(height: 22),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: Text(
                  _estadoVoz,
                  key: ValueKey(_estadoVoz),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: _loopIniciado
                        ? const Color(0xFF1E88E5)
                        : Colors.grey,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Ej: "Hirax, describe" • "Hirax, ayuda"',
              style: TextStyle(color: Colors.grey.shade700, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAcciones() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        children: [
          SizedBox(
            width: double.infinity, height: 64,
            child: ElevatedButton.icon(
              onPressed: _enviandoSos
                  ? null
                  : () => _enviarSos(desdePausa: true),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade700,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              icon: _enviandoSos
                  ? const SizedBox(
                      width: 20, height: 20,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2))
                  : const Icon(Icons.sos, color: Colors.white, size: 28),
              label: Text(
                _enviandoSos ? 'Enviando…' : 'EMERGENCIA SOS',
                style: const TextStyle(
                    color: Colors.white, fontSize: 18,
                    fontWeight: FontWeight.bold),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: _botonAccion(
                icono: Icons.qr_code, label: 'Mi QR',
                onTap: () async {
                  if (_user == null) return;
                  await _stt.pausarParaTts();
                  await _tts.hablar('Mostrando tu código QR.');
                  if (!mounted) { await _stt.reanudarTrasTts(); return; }
                  await Navigator.push(context, MaterialPageRoute(
                      builder: (_) => QrScreen(user: _user!)));
                  if (!mounted) return;
                  await _stt.reanudarTrasTts();
                },
              )),
              const SizedBox(width: 12),
              Expanded(child: _botonAccion(
                icono: Icons.message, label: 'Mensajes',
                onTap: () async {
                  if (_user == null) return;
                  await _stt.pausarParaTts();
                  await _tts.hablar('Abriendo mensajes.');
                  if (!mounted) { await _stt.reanudarTrasTts(); return; }
                  await Navigator.push(context, MaterialPageRoute(
                      builder: (_) => MensajesInvidenteScreen(uid: _user!.uid)));
                  if (!mounted) return;
                  await _stt.reanudarTrasTts();
                },
              )),
              const SizedBox(width: 12),
              Expanded(child: _botonAccion(
                icono: Icons.camera_alt_outlined, label: 'Describir',
                onTap: () => _ejecutarVision(
                  mensajeEspera: 'Analizando lo que hay frente a ti.',
                  accion: (img, dist) => _openai.describirEntorno(
                    imagenJpeg: img,
                    distanciaMetros: dist,
                  ),
                ),
              )),
              const SizedBox(width: 12),
              Expanded(child: _botonAccion(
                icono: Icons.help_outline, label: 'Ayuda',
                onTap: () async {
                  await _stt.pausarParaTts();
                  await _tts.hablar(SttService.textoAyuda);
                  await _stt.reanudarTrasTts();
                },
              )),
            ],
          ),
        ],
      ),
    );
  }

  Widget _botonAccion({
    required IconData icono,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1A1A),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.grey.shade800),
        ),
        child: Column(
          children: [
            Icon(icono, color: const Color(0xFF1E88E5), size: 26),
            const SizedBox(height: 5),
            Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}