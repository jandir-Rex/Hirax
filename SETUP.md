# Hirax - Setup Instructions

## 1. Agregar google-services.json
Descarga el archivo desde Firebase Console → Configuración del proyecto → Tu app Android
Colócalo en: `android/app/google-services.json`

## 2. Configurar Cloudinary Upload Preset
En Cloudinary Console → Settings → Upload → Add upload preset
- Preset name: `hirax_audios`
- Signing mode: Unsigned
Guárdalo y actualiza `lib/utils/constants.dart` con tu API Secret completo.

## 3. Instalar dependencias
```bash
flutter pub get
```

## 4. Permisos Android (ya configurados)
En `android/app/src/main/AndroidManifest.xml` agrega:
```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.RECORD_AUDIO"/>
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
<uses-permission android:name="android.permission.CAMERA"/>
```

## 5. Ejecutar
```bash
flutter run
```

## Estructura del proyecto
```
lib/
├── main.dart                    # Entry point + router por roles
├── models/
│   ├── user_model.dart          # Modelo usuario
│   ├── mensaje_model.dart       # Modelo mensaje
│   └── sos_model.dart           # Modelo alerta SOS
├── services/
│   ├── auth_service.dart        # Auth + vinculación
│   ├── tts_service.dart         # Text-to-Speech (Hirax habla)
│   ├── stt_service.dart         # Speech-to-Text (comandos de voz)
│   ├── mensaje_service.dart     # Mensajes + Cloudinary
│   └── sos_service.dart         # Alertas SOS + GPS
├── screens/
│   ├── auth/
│   │   └── login_screen.dart    # Login + registro + selector de rol
│   ├── invidente/
│   │   ├── invidente_home.dart  # Home con botón de voz grande
│   │   ├── qr_screen.dart       # QR de vinculación
│   │   └── mensajes_invidente_screen.dart
│   └── cuidador/
│       ├── cuidador_home.dart   # Dashboard del cuidador
│       ├── vincular_screen.dart # Vincular por código o QR
│       ├── grabar_mensaje_screen.dart
│       └── mapa_sos_screen.dart
└── utils/
    └── constants.dart           # Configuración central
```

## Comandos de voz disponibles
- "Hirax, muéstrame el QR"
- "Hirax, dime mi código"
- "Hirax, SOS / emergencia / ayuda"
- "Hirax, leer mensajes"
- "Hirax, describe el entorno" (cuando el bastón esté conectado)
