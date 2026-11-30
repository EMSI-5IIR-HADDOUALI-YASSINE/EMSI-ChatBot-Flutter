import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/auth_layout.dart';

const _bg = Color(0xFFF1F5F4);

/// Filières proposées (brochure EMSI).
const _filieres = <String>['IIR', 'IAII', 'GI', 'GESI', 'GC', 'GF'];

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _infoKey = GlobalKey<FormState>();
  final _pwdKey = GlobalKey<FormState>();

  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _newPwd = TextEditingController();
  final _confirmPwd = TextEditingController();

  String? _filiere;
  bool _pwdVisible = false;
  bool _savingInfo = false;
  bool _savingPwd = false;

  User? get _user => Supabase.instance.client.auth.currentUser;

  @override
  void initState() {
    super.initState();
    final meta = _user?.userMetadata ?? {};
    _name.text = (meta['display_name'] ?? '').toString();
    _phone.text = (meta['phone_number'] ?? '').toString();
    final f = (meta['filiere'] ?? '').toString();
    _filiere = _filieres.contains(f) ? f : null;
    _loadProfile();
  }

  /// Exercice 5 : lit la ligne de public.profiles (protégée par RLS :
  /// seul le propriétaire, auth.uid() = id, peut la lire/modifier).
  Future<void> _loadProfile() async {
    final id = _user?.id;
    if (id == null) return;
    try {
      final row = await Supabase.instance.client
          .from('profiles')
          .select()
          .eq('id', id)
          .maybeSingle();
      if (row == null || !mounted) return;
      setState(() {
        final n = (row['full_name'] ?? '').toString();
        if (n.isNotEmpty) _name.text = n;
        final p = (row['phone'] ?? '').toString();
        if (p.isNotEmpty) _phone.text = p;
        final f = (row['filiere'] ?? '').toString();
        if (_filieres.contains(f)) _filiere = f;
      });
    } catch (_) {
      // Table absente (script SQL pas encore exécuté) : on garde les
      // métadonnées de l'utilisateur.
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _newPwd.dispose();
    _confirmPwd.dispose();
    super.dispose();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveInfo() async {
    if (!_infoKey.currentState!.validate()) return;
    setState(() => _savingInfo = true);
    final client = Supabase.instance.client;
    final name = _name.text.trim();
    final phone = _phone.text.trim();
    try {
      // 1) Métadonnées de l'utilisateur (nom affiché dans le Drawer).
      await client.auth.updateUser(
        UserAttributes(
          data: {
            'display_name': name,
            'full_name': name,
            'phone_number': phone,
            'filiere': _filiere ?? '',
          },
        ),
      );
      // 2) Table profiles (exercice 5, RLS : une ligne par auth.uid()).
      var note = '';
      try {
        await client.from('profiles').upsert({
          'id': client.auth.currentUser!.id,
          'full_name': name,
          'phone': phone,
          'filiere': _filiere ?? '',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });
      } on PostgrestException {
        note = ' (table « profiles » introuvable : exécute supabase/profiles.sql)';
      }
      _toast('Profil mis à jour ✓$note');
    } on AuthException catch (e) {
      _toast('Échec de la mise à jour : ${e.message}');
    } catch (_) {
      _toast('Erreur réseau. Réessaie dans un instant.');
    } finally {
      if (mounted) setState(() => _savingInfo = false);
    }
  }

  Future<void> _changePassword() async {
    if (!_pwdKey.currentState!.validate()) return;
    setState(() => _savingPwd = true);
    try {
      await Supabase.instance.client.auth.updateUser(
        UserAttributes(password: _newPwd.text),
      );
      _newPwd.clear();
      _confirmPwd.clear();
      _toast('Mot de passe modifié ✓');
    } on AuthException catch (e) {
      _toast('Échec : ${e.message}');
    } catch (_) {
      _toast('Erreur réseau. Réessaie dans un instant.');
    } finally {
      if (mounted) setState(() => _savingPwd = false);
    }
  }

  Future<void> _logout() async {
    final nav = Navigator.of(context);
    try {
      await Supabase.instance.client.auth.signOut();
      // AuthGate affiche LoginPage ; on ferme cette page par-dessus.
      nav.popUntil((r) => r.isFirst);
    } on AuthException catch (e) {
      _toast('Logout failed: ${e.message}');
    } catch (_) {
      _toast('Network error during logout.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final shownName = _name.text.trim().isNotEmpty
        ? _name.text.trim()
        : (_user?.userMetadata?['display_name']?.toString().trim().isNotEmpty ==
                true
            ? _user!.userMetadata!['display_name'].toString()
            : 'Smart_App User');

    return Scaffold(
      backgroundColor: _bg,
      body: Column(
        children: [
          _ProfileHeader(
            name: shownName,
            email: _user?.email ?? 'Email unavailable',
            filiere: _filiere,
          ),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                  children: [
                    _Section(
                      icon: Icons.person_outline_rounded,
                      title: 'Informations personnelles',
                      child: Form(
                        key: _infoKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextFormField(
                              controller: _name,
                              textInputAction: TextInputAction.next,
                              onChanged: (_) => setState(() {}),
                              decoration: authInput(
                                'Nom affiché',
                                Icons.badge_outlined,
                              ),
                              validator: (v) => v == null || v.trim().isEmpty
                                  ? 'Please enter your name'
                                  : null,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              initialValue: _user?.email ?? '',
                              enabled: false,
                              decoration: authInput(
                                'Email (non modifiable)',
                                Icons.email_outlined,
                                suffix: const Icon(
                                  Icons.lock_outline_rounded,
                                  size: 18,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _phone,
                              keyboardType: TextInputType.phone,
                              decoration: authInput(
                                'Téléphone (facultatif)',
                                Icons.phone_outlined,
                              ),
                              validator: (v) {
                                final t = (v ?? '').trim();
                                if (t.isEmpty) return null;
                                return RegExp(r'^[+0-9 ()-]{6,20}$').hasMatch(t)
                                    ? null
                                    : 'Numéro invalide';
                              },
                            ),
                            const SizedBox(height: 18),
                            const Text(
                              'Filière',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF475569),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final f in _filieres)
                                  ChoiceChip(
                                    label: Text(f),
                                    selected: _filiere == f,
                                    showCheckmark: false,
                                    selectedColor: kTeal,
                                    backgroundColor: const Color(0xFFF8FAFC),
                                    side: BorderSide(
                                      color: _filiere == f
                                          ? kTeal
                                          : const Color(0xFFE2E8F0),
                                    ),
                                    labelStyle: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      color: _filiere == f
                                          ? Colors.white
                                          : const Color(0xFF334155),
                                    ),
                                    onSelected: (sel) => setState(
                                      () => _filiere = sel ? f : null,
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 22),
                            GradientButton(
                              label: 'Enregistrer les modifications',
                              loading: _savingInfo,
                              onPressed: _savingInfo ? null : _saveInfo,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _Section(
                      icon: Icons.shield_outlined,
                      title: 'Sécurité',
                      child: Form(
                        key: _pwdKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextFormField(
                              controller: _newPwd,
                              obscureText: !_pwdVisible,
                              textInputAction: TextInputAction.next,
                              decoration: authInput(
                                'Nouveau mot de passe',
                                Icons.lock_outline_rounded,
                                suffix: IconButton(
                                  icon: Icon(
                                    _pwdVisible
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    color: const Color(0xFF64748B),
                                  ),
                                  onPressed: () => setState(
                                    () => _pwdVisible = !_pwdVisible,
                                  ),
                                ),
                              ),
                              validator: validateStrongPassword,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: _confirmPwd,
                              obscureText: !_pwdVisible,
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: (_) =>
                                  _savingPwd ? null : _changePassword(),
                              decoration: authInput(
                                'Confirmer le mot de passe',
                                Icons.lock_outline_rounded,
                              ),
                              validator: (v) => v != _newPwd.text
                                  ? 'Passwords do not match'
                                  : null,
                            ),
                            const SizedBox(height: 20),
                            GradientButton(
                              label: 'Changer le mot de passe',
                              loading: _savingPwd,
                              onPressed: _savingPwd ? null : _changePassword,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    OutlinedButton.icon(
                      onPressed: _logout,
                      icon: const Icon(Icons.logout_rounded),
                      label: const Text(
                        'Se déconnecter',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFDC2626),
                        side: const BorderSide(color: Color(0xFFFECACA)),
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------- widgets

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.name,
    required this.email,
    required this.filiere,
  });

  final String name;
  final String email;
  final String? filiere;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [kTealDark, kTeal, kTealLight],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(32)),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
          child: Column(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  tooltip: 'Retour',
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: const Icon(Icons.arrow_back_rounded,
                      color: Colors.white),
                ),
              ),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withValues(alpha: 0.25),
                ),
                child: const CircleAvatar(
                  radius: 46,
                  backgroundImage: AssetImage('assets/images/avatar.jpg'),
                ),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                email,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 14,
                ),
              ),
              if (filiere != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'Filière $filiere',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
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

class _Section extends StatelessWidget {
  const _Section({
    required this.icon,
    required this.title,
    required this.child,
  });

  final IconData icon;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: kTeal.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: kTeal, size: 20),
              ),
              const SizedBox(width: 10),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          child,
        ],
      ),
    );
  }
}
