import 'package:flutter/material.dart';
import '../../services/auth_service.dart';
import '../../utils/constants.dart';
import '../invidente/invidente_home.dart';
import '../cuidador/cuidador_home.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _auth = AuthService();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _nombreCtrl = TextEditingController();

  bool _esRegistro = false;
  bool _cargando = false;
  String _rolSeleccionado = AppConstants.rolInvidente;
  String? _error;

  Future<void> _submit() async {
    setState(() { _cargando = true; _error = null; });
    try {
      if (_esRegistro) {
        final user = await _auth.registrar(
          nombre: _nombreCtrl.text.trim(),
          email: _emailCtrl.text.trim(),
          password: _passCtrl.text.trim(),
          rol: _rolSeleccionado,
        );
        if (user != null) _navegar(user.rol);
      } else {
        final user = await _auth.login(
          email: _emailCtrl.text.trim(),
          password: _passCtrl.text.trim(),
        );
        if (user != null) _navegar(user.rol);
      }
    } catch (e) {
      setState(() { _error = e.toString(); });
    } finally {
      setState(() { _cargando = false; });
    }
  }

  void _navegar(String rol) {
    if (rol == AppConstants.rolInvidente) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const InvidenteHome()),
      );
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const CuidadorHome()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 32),
              // Logo
              Center(
                child: Column(
                  children: [
                    Container(
                      width: 80,
                      height: 80,
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E88E5),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Icon(Icons.accessibility_new,
                          color: Colors.white, size: 44),
                    ),
                    const SizedBox(height: 16),
                    const Text('Hirax',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 32,
                            fontWeight: FontWeight.bold)),
                    const Text('Bastón Háptico Inteligente',
                        style: TextStyle(color: Colors.grey, fontSize: 14)),
                  ],
                ),
              ),
              const SizedBox(height: 40),

              // Tabs login / registro
              Row(
                children: [
                  Expanded(
                    child: _tab('Iniciar sesión', !_esRegistro, () {
                      setState(() => _esRegistro = false);
                    }),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _tab('Registrarse', _esRegistro, () {
                      setState(() => _esRegistro = true);
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 28),

              // Nombre (solo en registro)
              if (_esRegistro) ...[
                _campo('Nombre completo', _nombreCtrl, Icons.person),
                const SizedBox(height: 16),
              ],

              _campo('Correo electrónico', _emailCtrl, Icons.email),
              const SizedBox(height: 16),
              _campo('Contraseña', _passCtrl, Icons.lock, esPassword: true),
              const SizedBox(height: 16),

              // Selector de rol (solo en registro)
              if (_esRegistro) ...[
                const Text('Tipo de usuario',
                    style: TextStyle(color: Colors.grey, fontSize: 13)),
                const SizedBox(height: 10),
                _selectorRoles(),
                const SizedBox(height: 16),
              ],

              // Error
              if (_error != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(_error!,
                      style: const TextStyle(color: Colors.red, fontSize: 13)),
                ),

              const SizedBox(height: 24),

              // Botón principal
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: _cargando ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1E88E5),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _cargando
                      ? const CircularProgressIndicator(color: Colors.white)
                      : Text(
                          _esRegistro ? 'Crear cuenta' : 'Entrar',
                          style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: Colors.white),
                        ),
                ),
              ),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(String texto, bool activo, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: activo ? const Color(0xFF1E88E5) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: activo ? const Color(0xFF1E88E5) : Colors.grey.shade700,
          ),
        ),
        child: Text(
          texto,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: activo ? Colors.white : Colors.grey,
            fontWeight: activo ? FontWeight.bold : FontWeight.normal,
            fontSize: 14,
          ),
        ),
      ),
    );
  }

  Widget _campo(String label, TextEditingController ctrl, IconData icon,
      {bool esPassword = false}) {
    return TextField(
      controller: ctrl,
      obscureText: esPassword,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Colors.grey),
        prefixIcon: Icon(icon, color: Colors.grey),
        filled: true,
        fillColor: const Color(0xFF1A1A1A),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF1E88E5)),
        ),
      ),
    );
  }

  Widget _selectorRoles() {
    final roles = [
      {
        'valor': AppConstants.rolInvidente,
        'label': 'Invidente',
        'icono': Icons.accessibility_new
      },
      {
        'valor': AppConstants.rolCuidador,
        'label': 'Cuidador',
        'icono': Icons.favorite
      },
      {
        'valor': AppConstants.rolFamiliar,
        'label': 'Familiar',
        'icono': Icons.people
      },
    ];

    return Row(
      children: roles.map((r) {
        final seleccionado = _rolSeleccionado == r['valor'];
        return Expanded(
          child: GestureDetector(
            onTap: () =>
                setState(() => _rolSeleccionado = r['valor'] as String),
            child: Container(
              margin: const EdgeInsets.only(right: 6),
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: seleccionado
                    ? const Color(0xFF1E88E5).withValues(alpha: 0.2)
                    : const Color(0xFF1A1A1A),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: seleccionado
                      ? const Color(0xFF1E88E5)
                      : Colors.grey.shade800,
                ),
              ),
              child: Column(
                children: [
                  Icon(r['icono'] as IconData,
                      color: seleccionado
                          ? const Color(0xFF1E88E5)
                          : Colors.grey,
                      size: 22),
                  const SizedBox(height: 4),
                  Text(
                    r['label'] as String,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: seleccionado
                          ? const Color(0xFF1E88E5)
                          : Colors.grey,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}