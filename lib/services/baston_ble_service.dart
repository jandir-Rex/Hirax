// lib/services/baston_ble_service.dart
//
// BastonBleService — Singleton
// Escanea, conecta y envía credenciales WiFi al ESP32-S3 por BLE
// (formato JSON), y escucha la característica de estado para saber
// cuándo el bastón efectivamente logró conectarse a esa red.

import 'dart:async';
import 'dart:convert';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';

class BastonBleService {
  static final BastonBleService _instance = BastonBleService._internal();
  factory BastonBleService() => _instance;
  BastonBleService._internal();

  final _ble = FlutterReactiveBle();

  // ── UUIDs — deben coincidir EXACTO con el firmware (.ino) ────────────────
  static final serviceUuid   = Uuid.parse('12345678-1234-1234-1234-123456789abc');
  static final charWifiUuid  = Uuid.parse('12345678-1234-1234-1234-123456789abd');
  static final charEstadoUuid = Uuid.parse('12345678-1234-1234-1234-123456789abe');

  StreamSubscription<ConnectionStateUpdate>? _connSub;
  StreamSubscription<List<int>>? _estadoSub;
  String? _deviceIdActual;

  bool get conectado => _deviceIdActual != null;

  // ── Permisos (Android 12+) ────────────────────────────────────────────────

  Future<bool> solicitarPermisos() async {
    final scan = await Permission.bluetoothScan.request();
    final connect = await Permission.bluetoothConnect.request();
    return scan.isGranted && connect.isGranted;
  }

  // ── Escaneo ────────────────────────────────────────────────────────────────

  Stream<DiscoveredDevice> escanear() {
    return _ble.scanForDevices(withServices: [serviceUuid]);
  }

  Future<String?> _buscarBaston({Duration timeout = const Duration(seconds: 12)}) async {
    final completer = Completer<String?>();
    StreamSubscription<DiscoveredDevice>? sub;

    final timer = Timer(timeout, () {
      if (!completer.isCompleted) completer.complete(null);
      sub?.cancel();
    });

    sub = escanear().listen((device) {
      if (!completer.isCompleted) {
        completer.complete(device.id);
        timer.cancel();
        sub?.cancel();
      }
    }, onError: (e) {
      print('▶ [BLE] Error escaneando: $e');
      if (!completer.isCompleted) completer.complete(null);
    });

    return completer.future;
  }

  // ── Enviar credenciales WiFi por BLE ──────────────────────────────────────

  /// Busca el bastón, se conecta, envía {"ssid":"...","pass":"..."} y
  /// escucha la característica de estado. Llama a [onConectadoWifi] en
  /// cuanto el bastón confirme que logró conectarse a esa red.
  ///
  /// Devuelve true si se pudo conectar y escribir (no garantiza que el
  /// WiFi haya conectado del lado del bastón — eso llega async por
  /// [onConectadoWifi]).
  Future<bool> enviarCredenciales({
    required String ssid,
    required String pass,
    required void Function() onConectadoBle,
    void Function()? onConectadoWifi,
  }) async {
    await solicitarPermisos();

    final id = await _buscarBaston();
    if (id == null) {
      print('▶ [BLE] Bastón no encontrado (timeout de escaneo)');
      return false;
    }

    final conectado = await _conectarDispositivo(id);
    if (!conectado) {
      print('▶ [BLE] No se pudo conectar al bastón');
      return false;
    }

    _deviceIdActual = id;

    // El link BLE ya está establecido — este es el "Bastón conectado"
    // inmediato, independiente de si el WiFi/MQTT llegan a funcionar.
    onConectadoBle();

    try {
      await _ble.requestMtu(deviceId: id, mtu: 247);
    } catch (e) {
      print('▶ [BLE] requestMtu falló (no crítico): $e');
    }

    final charWifi = QualifiedCharacteristic(
      serviceId: serviceUuid,
      characteristicId: charWifiUuid,
      deviceId: id,
    );

    final payload = jsonEncode({'ssid': ssid, 'pass': pass});

    try {
      await _ble.writeCharacteristicWithResponse(
        charWifi,
        value: utf8.encode(payload),
      );
      print('▶ [BLE] Credenciales enviadas: $payload');
    } catch (e) {
      print('▶ [BLE] Error escribiendo credenciales: $e');
      return false;
    }

    if (onConectadoWifi != null) {
      _escucharEstado(id, onConectadoWifi);
    }
    return true;
  }

  Future<bool> _conectarDispositivo(String id) async {
    final completer = Completer<bool>();

    _connSub?.cancel();
    _connSub = _ble.connectToDevice(
      id: id,
      connectionTimeout: const Duration(seconds: 10),
    ).listen((update) {
      if (update.connectionState == DeviceConnectionState.connected) {
        if (!completer.isCompleted) completer.complete(true);
      } else if (update.connectionState == DeviceConnectionState.disconnected) {
        if (!completer.isCompleted) completer.complete(false);
        _deviceIdActual = null;
      }
    }, onError: (e) {
      print('▶ [BLE] Error de conexión: $e');
      if (!completer.isCompleted) completer.complete(false);
    });

    return completer.future.timeout(
      const Duration(seconds: 12),
      onTimeout: () => false,
    );
  }

  void _escucharEstado(String id, void Function() onConectadoWifi) {
    // Nota: esta señal (confirmación de WiFi desde el propio ESP32) queda
    // disponible por si se quiere usar como diagnóstico rápido, pero el
    // anuncio "Bastón listo para interacción" ya no depende de ella —
    // depende de BastonService.modoStream (MQTT), que es la señal
    // end-to-end real de que el bastón puede recibir comandos.
    final charEstado = QualifiedCharacteristic(
      serviceId: serviceUuid,
      characteristicId: charEstadoUuid,
      deviceId: id,
    );

    _estadoSub?.cancel();
    _estadoSub = _ble.subscribeToCharacteristic(charEstado).listen((data) {
      final valor = utf8.decode(data).trim();
      print('▶ [BLE] Estado recibido: $valor');
      if (valor == '1') {
        onConectadoWifi();
      }
    }, onError: (e) => print('▶ [BLE] Error escuchando estado: $e'));
  }

  Future<void> desconectar() async {
    await _connSub?.cancel();
    await _estadoSub?.cancel();
    _connSub = null;
    _estadoSub = null;
    _deviceIdActual = null;
  }
}