import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/auth_layout.dart';

class RegisterPage extends StatefulWidget {
  const RegisterPage({super.key});

  @override
  State<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<RegisterPage> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _confirmPasswordController =
      TextEditingController();
  final _formKey = GlobalKey<FormState>(); // Key for form validation
  bool _passwordVisible = false; // State variable to toggle password visibility

  String? _validateEmail(String? value) {
    if (value == null || value.isEmpty) {
      return 'Please enter your email';
    }
    final emailPattern = r'^[^@]+@[^@]+\.[^@]+';
    final regex = RegExp(emailPattern);
    if (!regex.hasMatch(value)) {
      return 'Enter a valid email address';
    }
    return null;
  }

  String? _validateConfirmPassword(String? value) {
    if (value == null || value.isEmpty) {
      return 'Please confirm your password';
    }
    if (value != _passwordController.text) {
      return 'Passwords do not match';
    }
    return null;
  }

  bool _loading = false;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final result = await Supabase.instance.client.auth.signUp(
        email: _emailController.text.trim(),
        password: _passwordController.text,
        data: {'display_name': _nameController.text.trim()},
      );
      if (!mounted) return;
      if (result.session == null) {
        // Confirmation email activée : l'utilisateur n'est pas connecté.
        messenger.showSnackBar(const SnackBar(
          content: Text('Check your email to confirm your account.'),
          duration: Duration(seconds: 6),
        ));
      }
      // Si une session existe, AuthGate affichera HomePage une fois
      // la page d'inscription fermée.
      Navigator.pop(context);
    } on AuthException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Registration failed: ${e.message}')),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Network error during registration.')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _eye() => IconButton(
        icon: Icon(
          _passwordVisible
              ? Icons.visibility_outlined
              : Icons.visibility_off_outlined,
          color: const Color(0xFF64748B),
        ),
        onPressed: () {
          setState(() {
            _passwordVisible = !_passwordVisible; // Toggle state
          });
        },
      );

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Create Account',
      subtitle: 'Rejoins l\'espace EMSI en quelques secondes',
      showBack: true,
      children: [
        Form(
          key: _formKey, // Associating the form with the key
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _nameController,
                textInputAction: TextInputAction.next,
                decoration: authInput('Display name', Icons.person_outline),
                validator: (v) => v == null || v.trim().isEmpty
                    ? 'Please enter your name'
                    : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _emailController,
                decoration: authInput('Email', Icons.email_outlined),
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                validator: _validateEmail, // Email validation logic
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _passwordController,
                obscureText: !_passwordVisible, // Toggle visibility
                textInputAction: TextInputAction.next,
                decoration: authInput(
                  'Password',
                  Icons.lock_outline_rounded,
                  suffix: _eye(),
                ).copyWith(
                  helperText: '8 caractères min., lettres et chiffres',
                ),
                validator: validateStrongPassword, // Exercice 3
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _confirmPasswordController,
                obscureText: !_passwordVisible, // Toggle visibility
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _loading ? null : _register(),
                decoration: authInput(
                  'Confirm Password',
                  Icons.lock_outline_rounded,
                  suffix: _eye(),
                ),
                validator: _validateConfirmPassword, // Password confirmation logic
              ),
              const SizedBox(height: 22),
              GradientButton(
                label: 'Register',
                loading: _loading,
                onPressed: _loading ? null : _register,
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    'Déjà un compte ?',
                    style: TextStyle(color: Color(0xFF64748B)),
                  ),
                  TextButton(
                    onPressed: _loading ? null : () => Navigator.pop(context),
                    child: const Text(
                      'Login here',
                      style: TextStyle(
                        color: kTeal,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
