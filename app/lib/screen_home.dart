import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'personal_style.dart';
import 'screen_saved.dart';
import 'widgets.dart';
import 'l10n.dart';

/// First run: which languages do you speak? Nothing is ticked for you.
class SetupScreen extends StatefulWidget {
  final PersonalStyle style;
  final VoidCallback onDone;
  final VoidCallback? onBack; // null on the very first run: there is nothing to go back to
  const SetupScreen({super.key, required this.style, required this.onDone, this.onBack});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _picked = <String>{};
  String _notes = 'hi-IN';

  @override
  void initState() {
    super.initState();
    _notes = widget.style.notesLang;
    _picked.addAll(widget.style.myLangs);
  }

  Future<void> _go() async {
    final s = widget.style;
    s.myLangs
      ..clear()
      ..addAll(_picked);
    s.notesLang = _notes;
    s.setupDone = true;
    await s.save();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: kNavy,
        body: TilayaBody(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // everything but the button scrolls, so it also fits a small phone or window
              Expanded(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (widget.onBack != null)
                TapScale(child: IconButton(
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back, color: kInk, size: 28),
                  tooltip: 'Back',
                  padding: EdgeInsets.zero,
                  alignment: Alignment.centerLeft,
                ))
              else
                const SizedBox(height: 4),
              const TilayaMark(size: 48),
              const SizedBox(height: 12),
              Text(tr('Speak your language'), style: TextStyle(color: kInk, fontSize: 28, fontWeight: FontWeight.w800, height: 1.15)),
              const SizedBox(height: 4),
              Text(tr('Choose all that you use. You can change this later.'), style: TextStyle(color: kSub, fontSize: 16)),
              const SizedBox(height: 10),
              Text(tr('App language'), style: const TextStyle(color: kSub, fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              UiLangPicker(style: widget.style),
              const SizedBox(height: 14),
              Text(tr('Languages I speak'), style: const TextStyle(color: kSub, fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in kLangs.entries)
                  FilterChip(
                    label: Text(e.value),
                    selected: _picked.contains(e.key),
                    showCheckmark: true,
                    onSelected: (v) => setState(() => v ? _picked.add(e.key) : _picked.remove(e.key)),
                  ),
              ]),
              const SizedBox(height: 16),
              Text(tr('Write my notes in'), style: TextStyle(color: kInk, fontSize: 17, fontWeight: FontWeight.w700)),
              DropdownButton<String>(
                isExpanded: true,
                dropdownColor: Colors.white,
                value: _notes,
                style: const TextStyle(color: kInk, fontSize: 17),
                items: [for (final e in kLangs.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setState(() => _notes = v ?? _notes),
              ),
              ]))),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: TapScale(child: FilledButton(
                  onPressed: _picked.isEmpty ? null : _go,
                  child: Text(tr(_picked.isEmpty ? 'Pick at least one language' : 'Continue'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 18)),
                )),
              ),
            ]),
          ),
        ),
      );
}

/// Checks the server once for a newer version and, if there is one, shows a dismissible
/// banner linking to the Play Store. Shows nothing while checking, on failure, or once dismissed.
class _UpdateBanner extends StatefulWidget {
  const _UpdateBanner();
  @override
  State<_UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<_UpdateBanner> {
  String? _url;
  bool _dismissed = false;

  @override
  void initState() {
    super.initState();
    Api.latestVersion().then((v) {
      if (v == null || !mounted) return;
      final (latest, url) = v;
      if (isNewerVersion(latest, kAppVersion)) setState(() => _url = url);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_url == null || _dismissed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: kMint,
        borderRadius: BorderRadius.circular(14),
        child: TapScale(child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => launchUrl(Uri.parse(_url!), mode: LaunchMode.externalApplication),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(children: [
              const Icon(Icons.system_update, color: kPrimary, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Text(tr('A new version of Tilaya is ready. Tap to update.'),
                    style: TextStyle(color: kInk, fontWeight: FontWeight.w700, fontSize: 14)),
              ),
              TapScale(child: IconButton(
                onPressed: () => setState(() => _dismissed = true),
                icon: const Icon(Icons.close, color: kSub, size: 18),
                tooltip: 'Dismiss',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              )),
            ]),
          ),
        )),
      ),
    );
  }
}

/// Home: one clear way to start talking, then the other things Tilaya does.
class HomeScreen extends StatelessWidget {
  final VoidCallback onTalk, onCapture, onNotes, onTranslate, onSettings;
  const HomeScreen({super.key, required this.onTalk, required this.onCapture, required this.onNotes, required this.onTranslate, required this.onSettings});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: TilayaWidth(
            child: _FadeIn(child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
              children: [
                Row(children: [
                  const TilayaMark(),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(tr('Tilaya'), style: TextStyle(fontSize: 25, fontWeight: FontWeight.w800)),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => const SavedScreen()),
                    ),
                    icon: const Icon(Icons.bookmark_border),
                    tooltip: tr('Saved'),
                  ),
                  SettingsGear(onPressed: onSettings, icon: Icons.settings_outlined, tooltip: tr('Settings')),
                ]),
                const SizedBox(height: 24),
                const _UpdateBanner(),
                Semantics(
                  header: true,
                  child: Text(tr('What can I help with?'), style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800, height: 1.1)),
                ),
                const SizedBox(height: 6),
                Text(tr('For students and everyday life, in your own language.'), style: const TextStyle(color: kSub, fontSize: 16)),
                const SizedBox(height: 16),
                TildaCard(
                  padding: const EdgeInsets.all(20),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    const Align(alignment: Alignment.centerLeft, child: TildaOrb(state: OrbState.idle, size: 106)),
                    const SizedBox(height: 6),
                    Text(tr('Talk to Tilaya'), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
                    Text(tr('Ask a question in your own language.'), style: TextStyle(color: kSub)),
                    const SizedBox(height: 16),
                    FilledButton.icon(onPressed: onTalk, icon: const Icon(Icons.mic), label: Text(tr('Start talking'))),
                  ]),
                ),
                const SizedBox(height: 24),
                Semantics(header: true, child: Text(tr('Tools'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                const SizedBox(height: 10),
                _HomeTool(icon: Icons.photo_camera_outlined, title: 'Capture', description: 'Read text from a photo', onTap: onCapture),
                _HomeTool(icon: Icons.notes, title: 'Take notes', description: 'Turn speech into notes', onTap: onNotes),
                _HomeTool(icon: Icons.translate, title: 'Translate', description: 'Two people, two languages', onTap: onTranslate),
              ],
            )),
          ),
        ),
      );
}

class _HomeTool extends StatelessWidget {
  const _HomeTool({required this.icon, required this.title, required this.description, required this.onTap});
  final IconData icon;
  final String title, description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TildaCard(
          color: Colors.white,
          onTap: onTap,
          child: Row(children: [
            DecoratedBox(
              decoration: BoxDecoration(color: kMint, borderRadius: BorderRadius.circular(12)),
              child: Padding(padding: const EdgeInsets.all(10), child: Icon(icon, color: kPrimary)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(tr(title), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text(tr(description), style: const TextStyle(color: kSub)),
              ]),
            ),
            const Icon(Icons.chevron_right, color: kSub),
          ]),
        ),
      );
}

// Eases the home screen in when it opens (fade + a small rise, 300 ms).
class _FadeIn extends StatelessWidget {
  const _FadeIn({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (_, t, c) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 12 * (1 - t)), child: c)),
      child: child,
    );
  }
}
