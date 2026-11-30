import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/auth_layout.dart';

/// Exercice 6 : définir un nouveau mot de passe après le lien de récupération.
///
/// Le lien reçu par email ouvre l'app avec une session « recovery » ;
/// on appelle alors auth.updateUser(UserAttributes(password: ...)).
class ResetPasswordPage extends StatefulWidget {
  const ResetPasswordPage({super.key});

  @override
  State<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends State<ResetPasswordPage> {
  final _formKey = GlobalKey<FormState>();
  final _pwd = TextEditingController();
  final _confirm = TextEditingController();
  bool _visible = false;
  bool _loading = false;

  /// Laisse 2 s au SDK pour échanger le code du lien contre une session.
  bool _checking = true;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _checking = false);
    });
  }

  @override
  void dispose() {
    _pwd.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  void _goHome() {
    Navigator.of(context).pushNamedAndRemoveUntil('/', (_) => false);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: _pwd.text),
      );
      _toast('Mot de passe mis à jour ✓');
      if (mounted) _goHome();
    } on AuthException catch (e) {
      _toast('Échec : ${e.message}');
    } catch (_) {
      _toast('Erreur réseau. Réessaie dans un instant.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = Supabase.instance.client.auth;
    return StreamBuilder<AuthState>(
      stream: auth.onAuthStateChange,
      builder: (context, _) {
        final hasSession = auth.currentSession != null;

        if (!hasSession && _checking) {
          return const AuthScaffold(
            title: 'Vérification du lien…',
            subtitle: 'Un instant, nous validons ta demande.',
            children: [Center(child: CircularProgressIndicator())],
          );
        }

        if (!hasSession) {
          return AuthScaffold(
            title: 'Lien invalide ou expiré',
            subtitle:
                'Demande un nouveau lien depuis « Forgot password? » et ouvre-le '
                'dans le même navigateur.',
            children: [
              GradientButton(
                label: 'Retour à la connexion',
                loading: false,
                onPressed: _goHome,
              ),
            ],
          );
        }

        return AuthScaffold(
          title: 'Nouveau mot de passe',
          subtitle: 'Choisis un mot de passe sécurisé pour ton compte.',
          children: [
            Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    controller: _pwd,
                    obscureText: !_visible,
                    textInputAction: TextInputAction.next,
                    decoration: authInput(
                      'Nouveau mot de passe',
                      Icons.lock_outline_rounded,
                      suffix: IconButton(
                        icon: Icon(
                          _visible
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          color: const Color(0xFF64748B),
                        ),
                        onPressed: () => setState(() => _visible = !_visible),
                      ),
                    ).copyWith(
                      helperText: '8 caractères min., lettres et chiffres',
                    ),
                    validator: validateStrongPassword,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _confirm,
                    obscureText: !_visible,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => _loading ? null : _submit(),
                    decoration: authInput(
                      'Confirmer le mot de passe',
                      Icons.lock_outline_rounded,
                    ),
                    validator: (v) =>
                        v != _pwd.text ? 'Passwords do not match' : null,
                  ),
                  const SizedBox(height: 22),
                  GradientButton(
                    label: 'Mettre à jour le mot de passe',
                    loading: _loading,
                    onPressed: _loading ? null : _submit,
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
