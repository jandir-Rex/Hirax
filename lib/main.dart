import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'firebase_options.dart';
import 'services/auth_service.dart';
import 'screens/auth/login_screen.dart';
import 'screens/invidente/invidente_home.dart';
import 'screens/cuidador/cuidador_home.dart';
import 'utils/constants.dart';
import 'package:wakelock_plus/wakelock_plus.dart';


void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  
  // Mantener pantalla encendida siempre
  WakelockPlus.enable();
  
  runApp(const HiraxApp());
}

class HiraxApp extends StatelessWidget {
  const HiraxApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Hirax',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF1E88E5),
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      home: const SplashRouter(),
    );
  }
}

class SplashRouter extends StatefulWidget {
  const SplashRouter({super.key});

  @override
  State<SplashRouter> createState() => _SplashRouterState();
}

class _SplashRouterState extends State<SplashRouter> {
  final _auth = AuthService();

  @override
  void initState() {
    super.initState();
    _redirigir();
  }

  Future<void> _redirigir() async {
    await Future.delayed(const Duration(milliseconds: 800));
    final firebaseUser = FirebaseAuth.instance.currentUser;

    if (firebaseUser == null) {
      _ir(const LoginScreen());
      return;
    }

    final user = await _auth.getUser(firebaseUser.uid);
    if (user == null) {
      _ir(const LoginScreen());
      return;
    }

    if (user.rol == AppConstants.rolInvidente) {
      _ir(const InvidenteHome());
    } else {
      _ir(const CuidadorHome());
    }
  }

  void _ir(Widget pantalla) {
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => pantalla),
    );
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      backgroundColor: Color(0xFF0A0A0A),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.accessibility_new, color: Color(0xFF1E88E5), size: 72),
            SizedBox(height: 16),
            Text('Hirax',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 36,
                    fontWeight: FontWeight.bold)),
            SizedBox(height: 8),
            Text('Bastón Háptico Inteligente',
                style: TextStyle(color: Colors.grey, fontSize: 14)),
            SizedBox(height: 40),
            CircularProgressIndicator(color: Color(0xFF1E88E5)),
          ],
        ),
      ),
    );
  }
}