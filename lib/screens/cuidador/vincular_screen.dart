import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../services/auth_service.dart';

class VincularScreen extends StatefulWidget {
  const VincularScreen({super.key});

  @override
  State<VincularScreen> createState() => _VincularScreenState();
}

class _VincularScreenState extends State<VincularScreen> {
  final _auth = AuthService();
  final _codigoCtrl = TextEditingController();
  bool _escaneando = false;
  bool _cargando = false;
  bool _yaEscaneado = false; // ← FIX: bloquea múltiples detecciones
  String? _error;
  bool _exito = false;

  Future<void> _vincular(String codigo) async {
    if (codigo.isEmpty) return;
    setState(() {
      _cargando = true;
      _error = null;
    });

    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    final error = await _auth.vincularConCodigo(codigo, uid);

    setState(() {
      _cargando = false;
      if (error != null) {
        _error = error;
        _yaEscaneado = false; // ← FIX: reset para poder reintentar
      } else {
        _exito = true;
      }
    });

    if (_exito) {
      await Future.delayed(const Duration(seconds: 2));
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('Vincular con invidente',
            style: TextStyle(color: Colors.white)),
      ),
      body: _exito
          ? _pantallaExito()
          : SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  // Tabs: código / QR
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() {
                            _escaneando = false;
                            _yaEscaneado = false; // ← FIX: reset al cambiar tab
                            _error = null;
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              color: !_escaneando
                                  ? const Color(0xFF1E88E5)
                                  : const Color(0xFF1A1A1A),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text('Código',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() {
                            _escaneando = true;
                            _yaEscaneado = false; // ← FIX: reset al cambiar tab
                            _error = null;
                          }),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              color: _escaneando
                                  ? const Color(0xFF1E88E5)
                                  : const Color(0xFF1A1A1A),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Text('Escanear QR',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),

                  if (!_escaneando) ...[
                    const Text(
                      'Ingresa el código de 6 dígitos que te dio el invidente',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey, fontSize: 14),
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _codigoCtrl,
                      textCapitalization: TextCapitalization.characters,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        letterSpacing: 8,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLength: 6,
                      decoration: InputDecoration(
                        hintText: 'AX7823',
                        hintStyle: const TextStyle(color: Colors.grey),
                        filled: true,
                        fillColor: const Color(0xFF1A1A1A),
                        counterText: '',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide:
                              const BorderSide(color: Color(0xFF1E88E5)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (_error != null)
                      Text(_error!,
                          style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: ElevatedButton(
                        onPressed: _cargando
                            ? null
                            : () => _vincular(_codigoCtrl.text.trim()),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1E88E5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: _cargando
                            ? const CircularProgressIndicator(
                                color: Colors.white)
                            : const Text('Vincular',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ] else ...[
                    const Text(
                      'Apunta la cámara al QR del invidente',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey, fontSize: 14),
                    ),
                    const SizedBox(height: 20),

                    // ← FIX: overlay de cargando sobre el scanner
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox(
                        height: 300,
                        child: Stack(
                          children: [
                            MobileScanner(
                              onDetect: (capture) {
                                if (_yaEscaneado || _cargando) return; // ← FIX
                                final barcode = capture.barcodes.first;
                                if (barcode.rawValue != null) {
                                  setState(() => _yaEscaneado = true); // ← FIX
                                  _vincular(barcode.rawValue!);
                                }
                              },
                            ),
                            // Overlay de cargando
                            if (_cargando)
                              Container(
                                color: Colors.black54,
                                child: const Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      CircularProgressIndicator(
                                          color: Colors.white),
                                      SizedBox(height: 16),
                                      Text('Vinculando...',
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 16)),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),

                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      Text(_error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () => setState(() {
                          _error = null;
                          _yaEscaneado = false; // ← FIX: reintentar
                        }),
                        child: const Text('Intentar de nuevo',
                            style: TextStyle(color: Color(0xFF1E88E5))),
                      ),
                    ],
                  ],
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
          Icon(Icons.check_circle, color: Colors.green, size: 80),
          SizedBox(height: 16),
          Text('¡Vinculado exitosamente!',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold)),
          SizedBox(height: 8),
          Text('Ya puedes enviar mensajes y recibir alertas SOS',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey, fontSize: 14)),
        ],
      ),
    );
  }
}