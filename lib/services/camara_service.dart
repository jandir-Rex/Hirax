import 'dart:typed_data';
import 'package:camera/camera.dart';

class CamaraService {
  static final CamaraService _instance = CamaraService._internal();
  factory CamaraService() => _instance;
  CamaraService._internal();

  CameraController? _controller;

  Future<Uint8List?> tomarFoto() async {
    try {
      final camaras = await availableCameras();
      if (camaras.isEmpty) {
        print('[CAMARA] No hay cámaras disponibles');
        return null;
      }

      // Cámara trasera preferida
      final camara = camaras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => camaras.first,
      );

      _controller = CameraController(
        camara,
        ResolutionPreset.medium, // 720p, suficiente para visión IA
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await _controller!.initialize();

      // Pausa para que el sensor ajuste exposición y foco
      await Future.delayed(const Duration(milliseconds: 700));

      final foto = await _controller!.takePicture();
      final bytes = await foto.readAsBytes();

      await _controller!.dispose();
      _controller = null;

      print('[CAMARA] Foto tomada: ${bytes.length} bytes');
      return bytes;

    } catch (e) {
      print('[CAMARA] Error: $e');
      await _controller?.dispose();
      _controller = null;
      return null;
    }
  }
}