import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../../../../app/theme/coetus_tokens.dart';
import '../../../../widgets/coetus_mascot.dart';
import '../../data/repositories/auth_repository_factory.dart';
import '../../data/services/age_gate_service.dart';
import '../widgets/birth_date_field.dart';
import '../widgets/delete_account_button.dart';

class AgeCheckPage extends StatefulWidget {
  const AgeCheckPage({super.key});
  @override
  State<AgeCheckPage> createState() => _AgeCheckPageState();
}

class _AgeCheckPageState extends State<AgeCheckPage> {
  final _form = GlobalKey<FormState>();
  final _service = AgeGateService();
  DateTime? _birthDate;
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _resume();
  }

  Future<void> _resume() async {
    try {
      if (await _service.isEligible()) await _finish();
    } catch (error) {
      if (mounted) setState(() => _error = ageGateError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finish() async {
    await AuthRepositoryFactory.create().getCurrentUser();
    if (mounted) context.go('/home');
  }

  Future<void> _submit() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _service.confirm(_birthDate!);
      await _finish();
    } catch (error) {
      if (mounted) setState(() => _error = ageGateError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CoetusColors.oat,
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(
                    child: CoetusMascot(size: 100, interactive: false),
                  ),
                  const SizedBox(height: 24),
                  Text(
                    'Birlikte öğrenmeden önce',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Coetus 16 yaş ve üzeri içindir. Devam etmek için doğum tarihini bir kez kaydet. '
                    'Tarihin profilinde görünmez; yalnızca sana açık özel kayıtta tutulur. '
                    'Bu kontrol kimliğini doğrulamaz. Mevcut tokenların ve hediye kayıtların korunur.',
                  ),
                  const SizedBox(height: 24),
                  BirthDateField(
                    value: _birthDate,
                    enabled: !_busy,
                    onChanged: (date) => setState(() => _birthDate = date),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      _error!,
                      style: const TextStyle(color: CoetusPalette.red),
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Text(
                      _busy ? 'Kontrol ediliyor…' : 'Kaydet ve devam et',
                    ),
                  ),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => FirebaseAuth.instance.signOut(),
                    child: const Text('Çıkış yap'),
                  ),
                  DeleteAccountButton(enabled: !_busy),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
