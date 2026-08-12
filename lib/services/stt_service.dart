import 'dart:async';
import 'package:flutter/services.dart';
import 'package:battery_plus/battery_plus.dart';

enum ComandoHirax {
  mostrarQr, decirCodigo, decirHora, decirFecha, decirBateria,
  decirNombre, irMensajes, irInicio, enviarSos, llamarCuidador,
  llamarContacto, describirEntorno, describirObjeto, leerTexto,
  encontrarBaston, activarDescanso, desactivarDescanso, pedirAyuda, desconocido,
}

class ResultadoComando {
  final ComandoHirax comando;
  final String? payload;
  const ResultadoComando(this.comando, {this.payload});
}

class SttService {
  static final SttService _instance = SttService._internal();
  factory SttService() => _instance;
  SttService._internal();

  final Battery _battery = Battery();

  static const _methodChannel = MethodChannel('com.example.hirax/audio');
  static const _eventChannel  = EventChannel('com.example.hirax/stt_events');

  bool _servicioActivo = false;
  StreamSubscription<dynamic>? _suscripcion;
  Function(String texto)? _onComandoDetectado;

  bool get estaActivo => _servicioActivo;

  Future<void> iniciarLoopContinuo({
    required Function(String texto) onComando,
  }) async {
    if (_servicioActivo) return;
    _onComandoDetectado = onComando;
    await _methodChannel.invokeMethod('iniciarServicio');
    _servicioActivo = true;

    _suscripcion = _eventChannel.receiveBroadcastStream().listen(
      (dynamic evento) {
        final raw = evento?.toString() ?? '';
        if (raw.isEmpty) return;

        final candidatos = raw.split('|');
        final conWakeWord = candidatos.firstWhere(
          (c) => _tieneWakeWord(_normalizar(c)),
          orElse: () => '',
        );

        final texto = conWakeWord.isNotEmpty ? conWakeWord : candidatos.first;

        if (texto.isNotEmpty) {
          print('[STT] Procesando: "$texto" (de: "$raw")');
          _onComandoDetectado?.call(texto);
        }
      },
      onError: (error) => print('[STT] Error: $error'),
    );

    print('[STT] Always-on iniciado.');
  }

  Future<void> detenerLoop() async {
    await _suscripcion?.cancel();
    _suscripcion = null;
    _onComandoDetectado = null;
    await _methodChannel.invokeMethod('detenerServicio');
    _servicioActivo = false;
  }

  Future<void> pausarParaTts() async {
    if (!_servicioActivo) return;
    await _methodChannel.invokeMethod('pausarServicio');
  }

  Future<void> reanudarTrasTts() async {
    if (!_servicioActivo) return;
    await _methodChannel.invokeMethod('reanudarServicio');
  }

  void pausarParaTtsSync() => pausarParaTts();
  void reanudarTrasTtsSync() => reanudarTrasTts();
  Future<void> detener() => detenerLoop();

  Future<String> obtenerEstadoBateria() async {
    try {
      final nivel   = await _battery.batteryLevel;
      final estado  = await _battery.batteryState;
      final cargando = estado == BatteryState.charging ? ', y está cargando' : '';
      return 'La batería está al $nivel por ciento$cargando.';
    } catch (e) {
      return 'No pude leer el nivel de batería.';
    }
  }

  // ── Intérprete de comandos ─────────────────────────────────────────────

  ResultadoComando interpretarComando(String texto) {
    final t = _normalizar(texto);
    print('[CMD] Interpretando: "$t"');

    if (!_tieneWakeWord(t)) {
      return const ResultadoComando(ComandoHirax.desconocido);
    }

    if (_match(t, ['ayuda', 'que puedes hacer', 'que sabes', 'comandos',
        'que haces', 'funciones', 'opciones', 'lista'])) {
      return const ResultadoComando(ComandoHirax.pedirAyuda);
    }

    if (_match(t, ['hora', 'que hora', 'dime la hora', 'que tiempo es'])) {
      return const ResultadoComando(ComandoHirax.decirHora);
    }

    if (_match(t, ['fecha', 'que dia', 'dia de hoy', 'que fecha',
        'dia estamos', 'hoy es'])) {
      return const ResultadoComando(ComandoHirax.decirFecha);
    }

    if (_match(t, ['bateria', 'carga', 'cuanta bateria',
        'nivel de bateria', 'como esta la bateria'])) {
      return const ResultadoComando(ComandoHirax.decirBateria);
    }

    if (_match(t, ['como me llamo', 'mi nombre', 'quien soy',
        'dime mi nombre', 'cual es mi nombre'])) {
      return const ResultadoComando(ComandoHirax.decirNombre);
    }

    if (_match(t, ['qr', 'codigo qr', 'muestrame el qr',
        'mostrar qr', 'mi qr', 'muestra el qr'])) {
      return const ResultadoComando(ComandoHirax.mostrarQr);
    }

    if (_match(t, ['mi codigo', 'el codigo', 'codigo de vinculacion',
        'cual es mi codigo', 'dime mi codigo', 'dime el codigo'])) {
      return const ResultadoComando(ComandoHirax.decirCodigo);
    }

    if (_match(t, ['llama al cuidador', 'llama a mi cuidador',
        'marca al cuidador', 'llama cuidador', 'contacta cuidador'])) {
      return const ResultadoComando(ComandoHirax.llamarCuidador);
    }

    final contacto = _extraerNombreContacto(t);
    if (contacto != null) {
      return ResultadoComando(ComandoHirax.llamarContacto, payload: contacto);
    }

    if (_match(t, ['sos', 'emergencia', 'necesito ayuda', 'manda alerta',
        'alerta', 'peligro', 'estoy en peligro', 'socorro'])) {
      return const ResultadoComando(ComandoHirax.enviarSos);
    }

    if (_match(t, ['mensajes', 'mis mensajes', 'leer mensajes',
        'ver mensajes', 'abrir mensajes', 'escuchar mensajes'])) {
      return const ResultadoComando(ComandoHirax.irMensajes);
    }

    if (_match(t, ['inicio', 'ir al inicio', 'volver',
        'pantalla principal', 'menu', 'home', 'regresar'])) {
      return const ResultadoComando(ComandoHirax.irInicio);
    }

    // ── Nuevos: cámara del bastón ──────────────────────────────────────────

    // "leer texto" va ANTES que "describir" para no capturarlo con _match genérico
    if (_match(t, ['lee', 'leer', 'que dice', 'que pone', 'lee esto',
        'leer texto', 'que dice aqui', 'que escribio', 'que esta escrito'])) {
      return const ResultadoComando(ComandoHirax.leerTexto);
    }

    if (_match(t, ['que objeto', 'que tengo', 'que es esto', 'identifica',
        'que cosa', 'que hay en mi mano', 'que tengo en la mano'])) {
      return const ResultadoComando(ComandoHirax.describirObjeto);
    }

    if (_match(t, ['describe', 'que hay', 'entorno', 'camara',
        'que ves', 'que hay enfrente', 'que hay delante', 'analiza'])) {
      return const ResultadoComando(ComandoHirax.describirEntorno);
    }

    // ── Nuevo: encontrar bastón ────────────────────────────────────────────
    if (_match(t, ['encuentra el baston', 'donde esta el baston',
        'busca el baston', 'buscar baston', 'encontrar baston',
        'donde esta mi baston', 'haz sonar el baston', 'pitar baston',
        'donde deje el baston', 'localiza el baston'])) {
      return const ResultadoComando(ComandoHirax.encontrarBaston);
    }

    // ── Nuevo: modo descanso del bastón ─────────────────────────────────────
    if (_match(t, ['descansa', 'modo descanso', 'pausa el baston',
        'pausa baston', 'deja de vibrar', 'apaga el sensor del baston',
        'ponte a descansar', 'quiero descansar', 'voy a descansar',
        'estoy sentado', 'estoy en reposo', 'estoy descansando'])) {
      return const ResultadoComando(ComandoHirax.activarDescanso);
    }

    if (_match(t, ['despierta', 'reactiva el baston', 'reactivate',
        'reanuda el baston', 'vuelve a funcionar', 'sal del descanso',
        'activa el sensor del baston', 'quita el descanso',
        'ya no estoy descansando', 'ya me pare', 'ya me levante'])) {
      return const ResultadoComando(ComandoHirax.desactivarDescanso);
    }

    print('[CMD] Wake word sin comando: "$t"');
    return const ResultadoComando(ComandoHirax.desconocido);
  }

  // ── Helpers ────────────────────────────────────────────────────────────

  String _normalizar(String t) => t
      .toLowerCase().trim()
      .replaceAll('á','a').replaceAll('é','e').replaceAll('í','i')
      .replaceAll('ó','o').replaceAll('ú','u').replaceAll('ü','u')
      .replaceAll('ñ','n').replaceAll('¿','').replaceAll('?','')
      .replaceAll('¡','').replaceAll('!','').replaceAll(',','');

  bool _tieneWakeWord(String t) => const [
    'hirax', 'hirac', 'hirak', 'hirack', 'hiracks', 'hiracs',
    'hierax', 'hierac', 'hierak', 'hierack',
    'hyrax', 'hyrac', 'hyrak',
    'herax', 'herac', 'herak', 'herack',
    'irax', 'irac', 'irak', 'irack', 'iracks',
    'yerax', 'yerac', 'yerak',
    'jirax', 'jirac', 'jirak', 'jirack',
    'jerax', 'jerac', 'jerak',
    'airax', 'airac', 'airak',
    'eirax', 'eirac', 'eirak',
    'iraq', 'iraqs', 'iraks', "airax", "eirax", 'hirap', "airack", 'hirav', 'hiracs', 'hiracks', 'hieracks', 'hyraxx',
    'hirap', 'hirav',
  ].any((v) => t.contains(v));

  bool _match(String texto, List<String> frases) =>
      frases.any((f) => texto.contains(f));

  String? _extraerNombreContacto(String t) {
    for (final re in [RegExp(r'llama a (.+)$'), RegExp(r'marca a (.+)$')]) {
      final m = re.firstMatch(t);
      if (m != null) {
        final nombre = m.group(1)!.trim();
        if (!nombre.contains('cuidador') && nombre.length > 2) return nombre;
      }
    }
    return null;
  }

  static const String textoAyuda =
      'Estos son mis comandos. '
      'Para la hora di: Hirax, hora. '
      'Para la fecha di: Hirax, fecha. '
      'Para la bateria di: Hirax, bateria. '
      'Para ver tu QR di: Hirax, QR. '
      'Para tu codigo di: Hirax, mi codigo. '
      'Para mensajes di: Hirax, mensajes. '
      'Para llamar di: Hirax, llama a mamá. '
      'Para emergencia di: Hirax, SOS. '
      'Para describir di: Hirax, describe. '
      'Para leer texto di: Hirax, lee esto. '
      'Para identificar objeto di: Hirax, qué tengo en la mano. '
      'Para encontrar el bastón di: Hirax, encuentra el bastón. '
      'Para pausar el bastón di: Hirax, descansa. '
      'Para reactivarlo di: Hirax, despierta. '
      'Para esta lista di: Hirax, ayuda.';
}