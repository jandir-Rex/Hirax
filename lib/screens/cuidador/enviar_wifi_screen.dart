// lib/screens/cuidador/enviar_wifi_screen.dart
//
// v2: Tras escanear el QR, las credenciales se muestran en una tarjeta de
// solo lectura (no editable) para que el cuidador confirme antes de enviar.
// Esto evita errores de tipeo y envíos accidentales. Solo al presionar
// "Enviar" se sube a Firestore.

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../services/wifi_vinculacion_service.dart';
import '../../models/wifi_config_model.dart';

class EnviarWifiScreen extends StatefulWidget {
  const EnviarWifiScreen({super.key});

  @override
  State<EnviarWifiScreen> createState() => _EnviarWifiScreenState();
}

class _EnviarWifiScreenState extends State<EnviarWifiScreen> {
  final _wifiService = WifiVinculacionService();
  final _scannerController = MobileScannerController();
  final _imagePicker = ImagePicker();

  // Credenciales parseadas del QR, pendientes de confirmación (aún no enviadas)
  Map<String, String>? _credencialPendiente;
  String? _tipoSeleccionado; // 'hotspot' | 'casa' | null (sin elegir aún)

  bool _procesandoImagen = false; // spinner al leer QR (cámara/galería)
  bool _enviando = false;         // spinner al confirmar envío
  String? _error;
  bool _exito = false;

  @override
  void dispose() {
    _scannerController.dispose();
    super.dispose();
  }

  // ── Captura y parseo del QR (no envía nada todavía) ────────────────────────

  void _onQrDetectado(String rawQr) {
    if (_credencialPendiente != null || _procesandoImagen) return;

    final parsed = WifiQrParser.parse(rawQr);
    if (parsed == null) {
      setState(() => _error = 'Ese código no es un QR de WiFi válido');
      return;
    }

    _scannerController.stop(); // pausa la cámara mientras se confirma
    setState(() {
      _credencialPendiente = parsed;
      _tipoSeleccionado = null;
      _error = null;
    });
  }

  Future<void> _subirDesdeGaleria() async {
    if (_procesandoImagen || _credencialPendiente != null) return;
    try {
      final XFile? archivo =
          await _imagePicker.pickImage(source: ImageSource.gallery);
      if (archivo == null) return; // usuario canceló

      setState(() => _procesandoImagen = true);

      final capture = await _scannerController.analyzeImage(archivo.path);
      final codigo = (capture?.barcodes.isNotEmpty ?? false)
          ? capture!.barcodes.first.rawValue
          : null;

      setState(() => _procesandoImagen = false);

      if (codigo == null) {
        setState(() => _error = 'No se encontró ningún código QR en esa imagen');
        return;
      }

      _onQrDetectado(codigo);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _procesandoImagen = false;
        _error = 'No se pudo leer la imagen: $e';
      });
    }
  }

  // ── Cancelar confirmación y volver a escanear ──────────────────────────────

  void _cancelarYReescanear() {
    setState(() {
      _credencialPendiente = null;
      _tipoSeleccionado = null;
      _error = null;
    });
    _scannerController.start();
  }

  // ── Confirmar y enviar (único punto donde se llama a Firestore) ───────────

  Future<void> _confirmarEnvio({bool forzarReemplazo = false}) async {
    if (_credencialPendiente == null || _tipoSeleccionado == null) return;

    setState(() {
      _enviando = true;
      _error = null;
    });

    String? resultado;
    try {
      resultado = await _wifiService.enviarCredenciales(
        ssid: _credencialPendiente!['ssid']!,
        pass: _credencialPendiente!['pass']!,
        tipo: _tipoSeleccionado!,
        origen: 'qr',
        forzarReemplazo: forzarReemplazo,
      );
    } catch (e) {
      resultado = 'Error de conexión o permisos: $e';
    }

    if (!mounted) return;

    if (resultado == 'CONFIRMAR_REEMPLAZO') {
      setState(() => _enviando = false);
      final confirmar = await _mostrarDialogoReemplazo();
      if (confirmar == true) {
        await _confirmarEnvio(forzarReemplazo: true);
      }
      return;
    }

    setState(() {
      _enviando = false;
      if (resultado == null) {
        _exito = true;
      } else {
        _error = resultado;
      }
    });
  }

  Future<bool?> _mostrarDialogoReemplazo() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        title: const Text('Ya hay un hotspot guardado',
            style: TextStyle(color: Colors.white)),
        content: const Text(
          'Esto reemplazará la red hotspot que el bastón usa como principal. ¿Continuar?',
          style: TextStyle(color: Colors.grey),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reemplazar', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('Enviar WiFi al bastón',
            style: TextStyle(color: Colors.white)),
      ),
      body: _exito
          ? _pantallaExito()
          : Padding(
              padding: const EdgeInsets.all(24),
              child: _credencialPendiente == null
                  ? _pantallaEscaneo()
                  : _pantallaConfirmacion(),
            ),
    );
  }

  // ── Pantalla 1: escanear (cámara o galería) ────────────────────────────────

  Widget _pantallaEscaneo() {
    return Column(
      children: [
        const Text(
          'Escanea el QR del router, o pide que la persona '
          'presente muestre el QR desde su propio celular',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.grey, fontSize: 14),
        ),
        const SizedBox(height: 20),
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            height: 300,
            child: Stack(
              children: [
                MobileScanner(
                  controller: _scannerController,
                  onDetect: (capture) {
                    final barcode = capture.barcodes.first;
                    if (barcode.rawValue != null) {
                      _onQrDetectado(barcode.rawValue!);
                    }
                  },
                ),
                if (_procesandoImagen)
                  Container(
                    color: Colors.black54,
                    child: const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextButton.icon(
          onPressed: _procesandoImagen ? null : _subirDesdeGaleria,
          icon: const Icon(Icons.photo_library, color: Color(0xFF1E88E5)),
          label: const Text('Subir QR desde galería',
              style: TextStyle(color: Color(0xFF1E88E5))),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.red)),
        ],
      ],
    );
  }

  // ── Pantalla 2: confirmación de solo lectura ───────────────────────────────

  Widget _pantallaConfirmacion() {
    final ssid = _credencialPendiente!['ssid']!;
    final pass = _credencialPendiente!['pass']!;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          const Icon(Icons.wifi_lock, color: Color(0xFF1E88E5), size: 48),
          const SizedBox(height: 12),
          const Text(
            'Red detectada — revisa antes de enviar',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 20),

          // ── Tarjeta de solo lectura ──────────────────────────────────────
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF1A1A1A),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.grey.shade800),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _campoSoloLectura('Nombre de red (SSID)', ssid, Icons.wifi),
                const Divider(color: Colors.grey, height: 24),
                _campoSoloLectura('Contraseña', pass, Icons.lock_outline),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Estos datos no se pueden editar. Si algo está mal, cancela y vuelve a escanear.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
          ),
          const SizedBox(height: 24),

          // ── Selector de tipo ─────────────────────────────────────────────
          const Text('¿Qué tipo de red es?',
              style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _chipTipo(
                  label: 'Hotspot del invidente',
                  valor: 'hotspot',
                  icono: Icons.smartphone,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _chipTipo(
                  label: 'Casa / otra',
                  valor: 'casa',
                  icono: Icons.house_outlined,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Elige "Hotspot" solo si es el punto de acceso del celular del invidente. '
            'Esa es la red que el bastón usará como principal.',
            style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
          ),

          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(_error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.red)),
          ],

          const SizedBox(height: 28),

          // ── Botones ──────────────────────────────────────────────────────
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _enviando ? null : _cancelarYReescanear,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    side: BorderSide(color: Colors.grey.shade700),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Cancelar', style: TextStyle(color: Colors.grey)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton(
                  onPressed: (_tipoSeleccionado == null || _enviando)
                      ? null
                      : () => _confirmarEnvio(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1E88E5),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _enviando
                      ? const SizedBox(
                          width: 20, height: 20,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2),
                        )
                      : const Text('Enviar',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _campoSoloLectura(String label, String valor, IconData icono) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icono, color: Colors.grey.shade500, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: TextStyle(color: Colors.grey.shade500, fontSize: 12)),
              const SizedBox(height: 2),
              SelectableText(
                valor.isEmpty ? '(sin contraseña)' : valor,
                style: const TextStyle(
                    color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chipTipo({
    required String label,
    required String valor,
    required IconData icono,
  }) {
    final seleccionado = _tipoSeleccionado == valor;
    return GestureDetector(
      onTap: () => setState(() => _tipoSeleccionado = valor),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
        decoration: BoxDecoration(
          color: seleccionado
              ? const Color(0xFF1E88E5).withOpacity(0.15)
              : const Color(0xFF1A1A1A),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: seleccionado ? const Color(0xFF1E88E5) : Colors.grey.shade800,
            width: seleccionado ? 2 : 1,
          ),
        ),
        child: Column(
          children: [
            Icon(icono,
                color: seleccionado ? const Color(0xFF1E88E5) : Colors.grey,
                size: 24),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: seleccionado ? Colors.white : Colors.grey,
                fontSize: 12,
                fontWeight: seleccionado ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pantallaExito() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.wifi, color: Colors.green, size: 80),
          SizedBox(height: 16),
          Text('¡Credenciales enviadas!',
              style: TextStyle(
                  color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
          SizedBox(height: 8),
          Text('El invidente será notificado por voz',
              style: TextStyle(color: Colors.grey, fontSize: 14)),
        ],
      ),
    );
  }
}