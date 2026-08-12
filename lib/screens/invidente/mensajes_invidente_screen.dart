import 'package:flutter/material.dart';
import 'package:audioplayers/audioplayers.dart';
import '../../services/mensaje_service.dart';
import '../../services/tts_service.dart';
import '../../services/stt_service.dart';
import '../../models/mensaje_model.dart';
import 'package:intl/intl.dart';

class MensajesInvidenteScreen extends StatefulWidget {
  final String uid;
  const MensajesInvidenteScreen({super.key, required this.uid});

  @override
  State<MensajesInvidenteScreen> createState() =>
      _MensajesInvidenteScreenState();
}

class _MensajesInvidenteScreenState extends State<MensajesInvidenteScreen> {
  final _mensajeService = MensajeService();
  final _tts = TtsService();
  final _stt = SttService();
  late final AudioPlayer _player;

  String? _reproduciendo;
  // FIX: lista mutable directa — se reemplaza completa en cada snapshot
  List<MensajeModel> _mensajes = [];

  @override
  void initState() {
    super.initState();
    _player = AudioPlayer();
    _anunciarYCargar();
    _escucharMensajes();
  }

  Future<void> _anunciarYCargar() async {
    _stt.pausarParaTts();
    await _tts.hablar('Pantalla de mensajes. Toca un mensaje para reproducirlo.');
    _stt.reanudarTrasTts();
  }

  void _escucharMensajes() {
    _mensajeService.escucharTodosMensajes(widget.uid).listen((lista) {
      if (!mounted) return;
      setState(() {
        // FIX: reemplazar lista completa en lugar de solo agregar
        // Así los cambios de estado (leido) también se reflejan
        _mensajes = lista;
      });
    });
  }

  Future<void> _reproducir(MensajeModel msg) async {
    print('▶ [MSG] Tocado mensaje id=${msg.id} url=${msg.url}');

    // Si toca el mismo mensaje que está sonando → detener
    if (_reproduciendo == msg.id) {
      await _player.stop();
      setState(() => _reproduciendo = null);
      _stt.reanudarTrasTts();
      return;
    }

    // Pausar el servicio STT antes de reproducir
    _stt.pausarParaTts();
    print('▶ [MSG] STT pausado');

    setState(() => _reproduciendo = msg.id);

    try {
      await _player.stop();

      // FIX: delay para que el foco de audio quede libre antes de play()
      await Future.delayed(const Duration(milliseconds: 300));

      print('▶ [MSG] Intentando reproducir: ${msg.url}');
      await _player.play(UrlSource(msg.url));
      print('▶ [MSG] play() llamado OK');

      await _mensajeService.marcarLeido(msg.id);

      // FIX: reanudar STT SOLO cuando el audio termina, no antes
      _player.onPlayerComplete.first.then((_) {
        if (mounted) setState(() => _reproduciendo = null);
        _stt.reanudarTrasTts();
        print('▶ [MSG] Reproducción completada');
      });
    } catch (e) {
      print('▶ [MSG] ERROR: $e');
      setState(() => _reproduciendo = null);
      _stt.reanudarTrasTts();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al reproducir: $e')),
        );
      }
    }
  }

  @override
  void dispose() {
    _player.stop();
    _player.dispose();
    _stt.reanudarTrasTts();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text('Mensajes', style: TextStyle(color: Colors.white)),
      ),
      body: _mensajes.isEmpty
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.inbox, color: Colors.grey, size: 48),
                  SizedBox(height: 12),
                  Text(
                    'No tienes mensajes aún',
                    style: TextStyle(color: Colors.grey),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _mensajes.length,
              itemBuilder: (_, i) {
                final msg = _mensajes[i];
                final reproduciendo = _reproduciendo == msg.id;
                final esLeido = msg.leido;

                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1A1A),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: reproduciendo
                          ? const Color(0xFF1E88E5)
                          : esLeido
                              ? Colors.grey.shade800
                              : const Color(0xFF1E88E5).withOpacity(0.5),
                      width: reproduciendo ? 2 : 1,
                    ),
                  ),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor:
                          const Color(0xFF1E88E5).withOpacity(0.2),
                      child: Icon(
                        reproduciendo ? Icons.stop : Icons.play_arrow,
                        color: const Color(0xFF1E88E5),
                      ),
                    ),
                    title: Row(
                      children: [
                        const Text(
                          'Mensaje de voz',
                          style: TextStyle(color: Colors.white),
                        ),
                        if (!esLeido) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1E88E5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Text(
                              'NUEVO',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      DateFormat('dd/MM/yyyy HH:mm').format(msg.timestamp),
                      style:
                          const TextStyle(color: Colors.grey, fontSize: 12),
                    ),
                    trailing: reproduciendo
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Color(0xFF1E88E5),
                            ),
                          )
                        : null,
                    onTap: () => _reproducir(msg),
                  ),
                );
              },
            ),
    );
  }
}