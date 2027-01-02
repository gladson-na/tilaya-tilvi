import 'package:flutter/material.dart';
import 'api.dart';
import 'l10n.dart';
import 'personal_style.dart';
import 'widgets.dart';

/// Asked once, on the first open after setup: does this person have a demo code?
/// Either answer is saved, so the question is never asked again. Settings > Demo code can change it later.
class DemoCodeScreen extends StatefulWidget {
  final PersonalStyle style;
  final VoidCallback onDone;
  const DemoCodeScreen({super.key, required this.style, required this.onDone});

  @override
  State<DemoCodeScreen> createState() => _DemoCodeScreenState();
}

class _DemoCodeScreenState extends State<DemoCodeScreen> {
  bool _enter = false, _checking = false, _bad = false;
  final _code = TextEditingController();

  Future<void> _finish(String code) async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _bad = false;
    });
    final ok = await Api.codeOk(code);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _checking = false;
        _bad = true;
      });
      return;
    }
    widget.style.demoCode = code;
    widget.style.codeAsked = true;
    Api.demoCode = code;
    await widget.style.save();
    if (mounted) widget.onDone();
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(child: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('Do you have a demo code?'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: kInk)),
              const SizedBox(height: 12),
              Text(tr('Only people with a code get the full speech engine. Everyone else can use Tilaya too.'),
                  textAlign: TextAlign.center, style: TextStyle(color: kSub)),
              const SizedBox(height: 32),
              if (_enter) ...[
                TextField(
                  controller: _code,
                  autofocus: true,
                  decoration: InputDecoration(
                      hintText: tr('Enter the code'), border: const OutlineInputBorder(), errorText: _bad ? tr('That code is not valid. Check it and try again.') : null, errorMaxLines: 3),
                ),
                const SizedBox(height: 16),
                TapScale(child: FilledButton(
                  onPressed: _checking ? null : () => _finish(_code.text.trim()),
                  child: Padding(padding: EdgeInsets.all(12), child: Text(_checking ? 'Checking…' : tr('Continue'))),
                )),
                const SizedBox(height: 8),
                TextButton(onPressed: () => setState(() => _enter = false), child: Text(tr('Back'))),
              ] else ...[
                TapScale(child: FilledButton(
                  onPressed: () => setState(() => _enter = true),
                  child: Padding(padding: EdgeInsets.all(12), child: Text(tr('Yes, I have a code'))),
                )),
                const SizedBox(height: 12),
                TapScale(child: OutlinedButton(
                  onPressed: () => _finish(''),
                  child: Padding(padding: const EdgeInsets.all(12), child: Text(tr("No, I don't"))),
                )),
              ],
            ],
          ))),
        ),
      ),
    );
  }
}
