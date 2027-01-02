import 'package:flutter/material.dart';

import 'l10n.dart';
import 'personal_style.dart';
import 'widgets.dart';

/// Optional sign-up: a name and an age picked on a wheel. Nothing leaves this phone.
/// Skipping is always allowed, so demos are never blocked.
class SignUpScreen extends StatefulWidget {
  const SignUpScreen({super.key, required this.style, required this.onDone});
  final PersonalStyle style;
  final VoidCallback onDone;

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  late final _name = TextEditingController(text: widget.style.userName);
  int _age = 20;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _finish({required bool save}) async {
    final s = widget.style;
    if (save) {
      s.userName = _name.text.trim();
      s.userAge = _age;
    }
    s.signupAsked = true;
    await s.save();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: TilayaBody(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Align(alignment: Alignment.centerLeft, child: TilayaMark(size: 48)),
              const SizedBox(height: 16),
              Text(tr('Welcome to Tilaya'), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, height: 1.1)),
              const SizedBox(height: 8),
              Text(tr('Tell us a little about you. This stays on this device.'), style: const TextStyle(color: kSub, fontSize: 16)),
              const SizedBox(height: 24),
              TextField(controller: _name, textCapitalization: TextCapitalization.words, decoration: InputDecoration(hintText: tr('Your name'))),
              const SizedBox(height: 24),
              Text(tr('Your age'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              NumberWheel(min: 10, max: 100, value: _age, onChanged: (v) => setState(() => _age = v)),
              if (_age < 18)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(tr('Under 18? Please ask a parent or guardian to be with you.'), style: const TextStyle(color: kSub)),
                ),
              const SizedBox(height: 24),
              SizedBox(height: 54, child: TapScale(child: FilledButton(onPressed: () => _finish(save: true), child: Text(tr('Continue'))))),
              const SizedBox(height: 12),
              SizedBox(
                height: 50,
                child: TapScale(
                  child: OutlinedButton.icon(
                    onPressed: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Google sign-in is coming soon.')))),
                    icon: const Icon(Icons.account_circle_outlined),
                    label: Text(tr('Continue with Google')),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              TextButton(onPressed: () => _finish(save: false), child: Text(tr('Skip for now'))),
            ]),
          ),
        ),
      );
}
