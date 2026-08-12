import 'package:flutter/material.dart';
import 'package:flutter_sound/flutter_sound.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import '../../services/mensaje_service.dart';

class GrabarMensajeScreen extends StatefulWidget {
  final String deUid;
  final String paraUid;

  const GrabarMensajeScreen({
    super.key,
    required this.deUid,
    required this.paraUid,
  });

  @override
  State<GrabarMensajeScreen> createState() => _GrabarMensajeScreenState();
}

class _GrabarMensajeScreenState extends State<GrabarMensajeScreen> {
  final _recorder = FlutterSoundRecorder();
  final _player = FlutterSoundPlayer();
  final _mensajeService = MensajeService();

  bool _grabando = false;
  bool _reproduciendo = false;
  bool _enviando = false;
  bool _enviado = false;
  String? _archivoPath;

  @override
  void initState() {
    super.initState();
    _inicializar();
  }

  Future<void> _inicializar() async {
    await Permission.microphone.request();
    await _recorder.openRecorder();
    await _player.openPlayer();
  }

  Future<void> _toggleGrabar() async {
  if (_grabando) {
    await _recorder.stopRecorder();
    setState(() => _grabando = false);
  } else {
    final dir = await getTemporaryDirectory();
    _archivoPath = '${dir.path}/mensaje_${DateTime.now().millisecondsSinceEpoch}.aac';
    await _recorder.startRecorder(
      toFile: _archivoPath,
      codec: Codec.aacADTS,
    );
    setState(() => _grabando = true); // ← sin tocar _archivoPath
  }
}

  Future<void> _reproducir() async {
    if (_archivoPath == null) return;
    if (_reproduciendo) {
      await _player.stopPlayer();
      setState(() => _reproduciendo = false);
    } else {
      setState(() => _reproduciendo = true);
      await _player.startPlayer(
        fromURI: _archivoPath,
        whenFinished: () => setState(() => _reproduciendo = false),
      );
    }
  }

  Future<void> _enviar() async {
    if (_archivoPath == null) return;
    setState(() => _enviando = true);

    try {
      await _mensajeService.enviarAudio(
        archivoPath: _archivoPath!,
        deUid: widget.deUid,
        paraUid: widget.paraUid,
      );
      setState(() { _enviando = false; _enviado = true; });
      await Future.delayed(const Duration(seconds: 2));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      setState(() => _enviando = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al enviar: $e')),
      );
    }
  }

  @override
  void dispose() {
    _recorder.closeRecorder();
    _player.closePlayer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('Enviar mensaje de voz',
            style: TextStyle(color: Colors.white)),
      ),
      body: _enviado
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_circle, color: Colors.green, size: 80),
                  SizedBox(height: 16),
                  Text('¡Mensaje enviado!',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.bold)),
                  SizedBox(height: 8),
                  Text('El invidente lo recibirá en audio',
                      style: TextStyle(color: Colors.grey)),
                ],
              ),
            )
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Graba un mensaje de voz\npara el invidente',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey, fontSize: 16),
                    ),
                    const SizedBox(height: 48),

                    // Botón grabar
                    GestureDetector(
                      onTap: _toggleGrabar,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        width: 140,
                        height: 140,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _grabando
                              ? Colors.red.withOpacity(0.2)
                              : const Color(0xFF1A1A1A),
                          border: Border.all(
                            color: _grabando ? Colors.red : Colors.grey.shade700,
                            width: 3,
                          ),
                        ),
                        child: Icon(
                          _grabando ? Icons.stop : Icons.mic,
                          color: _grabando ? Colors.red : Colors.white,
                          size: 56,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _grabando ? 'Grabando... (toca para detener)' : 'Toca para grabar',
                      style: TextStyle(
                        color: _grabando ? Colors.red : Colors.grey,
                        fontSize: 14,
                      ),
                    ),

                    const SizedBox(height: 40),

                    // Controles post-grabación
                    if (_archivoPath != null && !_grabando) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Reproducir
                          ElevatedButton.icon(
                            onPressed: _reproducir,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1A1A1A),
                              side: const BorderSide(color: Color(0xFF1E88E5)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: Icon(
                              _reproduciendo ? Icons.stop : Icons.play_arrow,
                              color: const Color(0xFF1E88E5),
                            ),
                            label: Text(
                              _reproduciendo ? 'Detener' : 'Escuchar',
                              style: const TextStyle(color: Color(0xFF1E88E5)),
                            ),
                          ),
                          const SizedBox(width: 12),
                          // Grabar de nuevo
                          ElevatedButton.icon(
                            onPressed: () => setState(() => _archivoPath = null),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF1A1A1A),
                              side: BorderSide(color: Colors.grey.shade700),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.refresh, color: Colors.grey),
                            label: const Text('Repetir',
                                style: TextStyle(color: Colors.grey)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: ElevatedButton.icon(
                          onPressed: _enviando ? null : _enviar,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1E88E5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: _enviando
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                      color: Colors.white, strokeWidth: 2),
                                )
                              : const Icon(Icons.send, color: Colors.white),
                          label: Text(
                            _enviando ? 'Enviando...' : 'Enviar mensaje',
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}
