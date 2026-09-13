class AppConstants {
  // Cloudinary
  static const String cloudinaryCloudName = 'dttmlxgvv';
  static const String cloudinaryApiKey = '924316843838115';
  static const String cloudinaryApiSecret = '01WjDUzA1lONbKRaMPseN7WeZg0';
  static const String cloudinaryUploadPreset = 'hirax_audios';

  // Roles
  static const String rolInvidente = 'invidente';
  static const String rolCuidador = 'cuidador';
  static const String rolFamiliar = 'familiar';

  // Comando de voz
  static const String comandoVoz = 'hirax';

  // Colecciones Firestore
  static const String colUsers = 'users';
  static const String colMensajes = 'mensajes';
  static const String colSos = 'sos';
  static const String colWifiConfig = 'wifi_config';       // ← NUEVO: credencial activa por invidente
  static const String colWifiHistorial = 'wifi_historial'; // ← NUEVO: histórico para deduplicación

  // Máximo cuidadores por invidente
  static const int maxCuidadores = 2;

  // Google Vision API
  static const String googleVisionApiKey = 'AIzaSyBh5Cbqk4QOyHfUQQSmzzZafrg-ef8ShqM';
  static const String googleVisionUrl =
      'https://vision.googleapis.com/v1/images:annotate';

  // OpenAI API
  static const String openAiApiKey = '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';
  static const String openAiUrl = 'https://api.openai.com/v1/chat/completions';
  static const String openAiModel = 'gpt-4o';
}