// lib/services/baston_service.dart
//
// BastonService v5 — Dual-mode: HTTP local (WiFi) + MQTT nube (HiveMQ Cloud)
// v5: + soporte para Modo Descanso (pausa sensor/motores en reposo)
// Corregido para mqtt_client API real (^9.x / ^10.x)
//
// pubspec.yaml:
//   mqtt_client: ^10.0.0
//   http: ^1.2.0
//   shared_preferences: ^2.2.0

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ── Constantes MQTT HiveMQ Cloud ─────────────────────────────────────────────
const String _kMqttHost   = 'b6184e5aef9f47988393a5f61e1ee483.s1.eu.hivemq.cloud';
const int    _kMqttPort   = 8883;
const String _kMqttUser   = 'Baston_Intellij';
const String _kMqttPass   = 'Proyecto_B@s05062026';

// ── Topics ────────────────────────────────────────────────────────────────────
const String _kTEstado  = 'hirax/estado';
const String _kTAlerta  = 'hirax/alerta';
const String _kTCmd     = 'hirax/cmd';
const String _kTFotoReq = 'hirax/foto_req';
const String _kTFoto    = 'hirax/foto';

// ── Pref key IP local ─────────────────────────────────────────────────────────
const String _kPrefIp = 'baston_ip';

// ─────────────────────────────────────────────────────────────────────────────
//  Modelo Estado
// ─────────────────────────────────────────────────────────────────────────────
class EstadoBaston {
  final int    distancia;
  final bool   motores;
  final bool   sensor;
  final bool   camara;
  final bool   alerta;
  final bool   descanso;
  final String ip;
  final bool   mqttConectado;
  final int    heap;
  final int    psram;
  final int    uptime;

  const EstadoBaston({
    this.distancia    = 9999,
    this.motores      = false,
    this.sensor       = false,
    this.camara       = false,
    this.alerta       = false,
    this.descanso     = false,
    this.ip           = '',
    this.mqttConectado = false,
    this.heap         = 0,
    this.psram        = 0,
    this.uptime       = 0,
  });

  factory EstadoBaston.fromJson(Map<String, dynamic> j) => EstadoBaston(
    distancia    : (j['dist']    as num?)?.toInt() ?? 9999,
    motores      : j['motores']  as bool?          ?? false,
    sensor       : j['sensor']   as bool?          ?? false,
    camara       : j['camara']   as bool?          ?? false,
    alerta       : j['alerta']   as bool?          ?? false,
    descanso     : j['descanso'] as bool?          ?? false,
    ip           : j['ip']       as String?        ?? '',
    mqttConectado: j['mqtt']     as bool?          ?? false,
    heap         : (j['heap']    as num?)?.toInt() ?? 0,
    psram        : (j['psram']   as num?)?.toInt() ?? 0,
    uptime       : (j['uptime']  as num?)?.toInt() ?? 0,
  );

  double? get distanciaMetros =>
      (distancia > 0 && distancia < 9000) ? distancia / 1000.0 : null;
}

enum ModoConexion { wifi, mqtt, desconectado }

// ─────────────────────────────────────────────────────────────────────────────
//  BastonService — Singleton
// ─────────────────────────────────────────────────────────────────────────────
class BastonService {
  static final BastonService _instance = BastonService._internal();
  factory BastonService() => _instance;
  BastonService._internal();

  // ── Estado público ────────────────────────────────────────────────────────
  ModoConexion get modo       => _modo;
  EstadoBaston get estado     => _estado;
  bool         get conectado  => _modo != ModoConexion.desconectado;
  bool         get enDescanso => _estado.descanso;

  // ── Streams ───────────────────────────────────────────────────────────────
  Stream<EstadoBaston> get estadoStream => _estadoCtrl.stream;
  Stream<bool>         get alertaStream => _alertaCtrl.stream;
  Stream<Uint8List>    get fotoStream   => _fotoCtrl.stream;
  Stream<ModoConexion> get modoStream   => _modoCtrl.stream;

  // ── Privados ──────────────────────────────────────────────────────────────
  ModoConexion _modo   = ModoConexion.desconectado;
  EstadoBaston _estado = const EstadoBaston();
  String       _ipLocal = '';

  final _estadoCtrl = StreamController<EstadoBaston>.broadcast();
  final _alertaCtrl = StreamController<bool>.broadcast();
  final _fotoCtrl   = StreamController<Uint8List>.broadcast();
  final _modoCtrl   = StreamController<ModoConexion>.broadcast();

  MqttServerClient?      _client;
  Timer?                 _pollTimer;
  bool                   _conectando = false;
  Completer<Uint8List?>? _fotoCompleter;

  // =========================================================================
  //  INIT
  // =========================================================================
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _ipLocal = prefs.getString(_kPrefIp) ?? '';

    final wifiOk = _ipLocal.isNotEmpty && await _probarWifi();
    if (wifiOk) {
      _setModo(ModoConexion.wifi);
      _iniciarPollWifi();
    } else {
      await _conectarMqtt();
    }
  }

  Future<void> guardarIpLocal(String ip) async {
    _ipLocal = ip;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPrefIp, ip);
  }

  // =========================================================================
  //  COMANDOS PÚBLICOS
  // =========================================================================
  Future<bool> encontrar()          => _cmd('encontrar');
  Future<bool> beep()               => _cmd('beep');
  Future<bool> motoresOn()          => _cmd('motores_on');
  Future<bool> motoresOff()         => _cmd('motores_off');
  Future<bool> activarDescanso()    => _cmd('descanso_on');
  Future<bool> desactivarDescanso() => _cmd('descanso_off');

  Future<Uint8List?> tomarFoto() async {
    if (_modo == ModoConexion.wifi) return _fotoHttp();
    if (_modo == ModoConexion.mqtt) return _fotoMqtt();
    return null;
  }

  Future<double?> obtenerDistanciaMetros() async {
    if (_modo == ModoConexion.wifi) await _pollEstadoHttp();
    return _estado.distanciaMetros;
  }

  Future<bool> verificarConexion() async {
    if (_modo == ModoConexion.wifi) return _probarWifi();
    if (_modo == ModoConexion.mqtt) return _mqttConectado;
    return false;
  }

  bool get _mqttConectado =>
      _client?.connectionStatus?.state == MqttConnectionState.connected;

  // =========================================================================
  //  WiFi — HTTP local
  // =========================================================================
  Future<bool> _probarWifi() async {
    if (_ipLocal.isEmpty) return false;
    try {
      final r = await http
          .get(Uri.parse('http://$_ipLocal/estado'))
          .timeout(const Duration(seconds: 3));
      return r.statusCode == 200;
    } catch (_) { return false; }
  }

  void _iniciarPollWifi() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollEstadoHttp(),
    );
  }

  Future<void> _pollEstadoHttp() async {
    if (_ipLocal.isEmpty) return;
    try {
      final r = await http
          .get(Uri.parse('http://$_ipLocal/estado'))
          .timeout(const Duration(seconds: 3));
      if (r.statusCode == 200) {
        _estado = EstadoBaston.fromJson(
          jsonDecode(r.body) as Map<String, dynamic>,
        );
        _estadoCtrl.add(_estado);
      }
    } catch (_) {
      _pollTimer?.cancel();
      _setModo(ModoConexion.desconectado);
      await _conectarMqtt();
    }
  }

  Future<Uint8List?> _fotoHttp() async {
    try {
      final r = await http
          .get(Uri.parse('http://$_ipLocal:81/foto'))
          .timeout(const Duration(seconds: 10));
      if (r.statusCode == 200) return r.bodyBytes;
    } catch (e) { print('[Baston] fotoHttp error: $e'); }
    return null;
  }

  Future<bool> _cmdHttp(String cmd) async {
    try {
      final r = await http
          .post(Uri.parse('http://$_ipLocal/cmd'), body: cmd)
          .timeout(const Duration(seconds: 5));
      return r.statusCode == 200;
    } catch (_) { return false; }
  }

  // =========================================================================
  //  MQTT — HiveMQ Cloud TLS
  // =========================================================================
  Future<void> _conectarMqtt() async {
    if (_conectando) return;
    _conectando = true;

    final clientId = 'hirax-flutter-${DateTime.now().millisecondsSinceEpoch}';

    _client = MqttServerClient(_kMqttHost, clientId)
      ..port                       = _kMqttPort
      ..secure                     = true
      ..keepAlivePeriod            = 60
      ..connectTimeoutPeriod       = 15000
      ..autoReconnect              = true
      ..resubscribeOnAutoReconnect = true
      ..logging(on: false);

    _client!.onBadCertificate = (dynamic _) => true;

    _client!.onConnected     = _onConectado;
    _client!.onDisconnected  = _onDesconectado;
    _client!.onAutoReconnect = () => print('[MQTT] Reconectando...');
    _client!.onAutoReconnected = () {
      print('[MQTT] Reconectado ✓');
      _suscribir();
    };

    _client!.connectionMessage = MqttConnectMessage()
        .withClientIdentifier(clientId)
        .withWillTopic('hirax/offline')
        .withWillMessage('flutter-offline')
        .startClean()
        .withWillQos(MqttQos.atLeastOnce);

    try {
      final status = await _client!.connect(_kMqttUser, _kMqttPass);
      print('[MQTT] Connect status: ${status?.state}');
    } catch (e) {
      print('[MQTT] Error al conectar: $e');
      _client!.disconnect();
      _setModo(ModoConexion.desconectado);
    } finally {
      _conectando = false;
    }
  }

  void _onConectado() {
    print('[MQTT] Conectado a HiveMQ ✓');
    _setModo(ModoConexion.mqtt);
    _suscribir();
  }

  void _onDesconectado() {
    print('[MQTT] Desconectado');
    if (_modo == ModoConexion.mqtt) _setModo(ModoConexion.desconectado);
  }

  void _suscribir() {
    if (!_mqttConectado) return;
    _client!.subscribe(_kTEstado, MqttQos.atMostOnce);
    _client!.subscribe(_kTAlerta, MqttQos.atMostOnce);
    _client!.subscribe(_kTFoto,   MqttQos.atMostOnce);

    _client!.updates!.listen((List<MqttReceivedMessage<MqttMessage>> msgs) {
      for (final msg in msgs) {
        final topic  = msg.topic;
        final pubMsg = msg.payload as MqttPublishMessage;
        final raw    = MqttPublishPayload.bytesToStringAsString(
          pubMsg.payload.message,
        );

        switch (topic) {
          case _kTEstado:
            try {
              _estado = EstadoBaston.fromJson(
                jsonDecode(raw) as Map<String, dynamic>,
              );
              _estadoCtrl.add(_estado);
            } catch (_) {}
            break;

          case _kTAlerta:
            _alertaCtrl.add(raw.trim() == '1');
            break;

          case _kTFoto:
            try {
              final bytes = base64Decode(raw.trim());
              _fotoCtrl.add(bytes);
              if (_fotoCompleter != null && !_fotoCompleter!.isCompleted) {
                _fotoCompleter!.complete(bytes);
                _fotoCompleter = null;
              }
            } catch (e) {
              print('[MQTT] Error decodificando foto: $e');
              _fotoCompleter?.complete(null);
              _fotoCompleter = null;
            }
            break;
        }
      }
    });
  }

  Future<bool> _cmdMqtt(String cmd) async {
    if (!_mqttConectado) return false;
    final builder = MqttClientPayloadBuilder()..addString(cmd);
    _client!.publishMessage(_kTCmd, MqttQos.atLeastOnce, builder.payload!);
    return true;
  }

  Future<Uint8List?> _fotoMqtt() async {
    if (!_mqttConectado) return null;
    _fotoCompleter = Completer<Uint8List?>();

    final builder = MqttClientPayloadBuilder()..addString('1');
    _client!.publishMessage(_kTFotoReq, MqttQos.atLeastOnce, builder.payload!);

    try {
      return await _fotoCompleter!.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () { _fotoCompleter = null; return null; },
      );
    } catch (_) {
      _fotoCompleter = null;
      return null;
    }
  }

  // =========================================================================
  //  CMD unificado
  // =========================================================================
  Future<bool> _cmd(String cmd) async {
    if (_modo == ModoConexion.wifi) {
      final ok = await _cmdHttp(cmd);
      if (ok) return true;
      print('[Baston] WiFi falló → intentando MQTT');
    }
    if (_mqttConectado) return _cmdMqtt(cmd);
    await _conectarMqtt();
    return false;
  }

  // =========================================================================
  //  Helpers
  // =========================================================================
  void _setModo(ModoConexion m) {
    if (_modo == m) return;
    _modo = m;
    _modoCtrl.add(m);
    print('[Baston] Modo: ${m.name}');
  }

  void dispose() {
    _pollTimer?.cancel();
    _client?.disconnect();
    _estadoCtrl.close();
    _alertaCtrl.close();
    _fotoCtrl.close();
    _modoCtrl.close();
  }
}