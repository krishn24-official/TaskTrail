import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

/// Web addresses: http(s)://… or www.…
final linkPattern = RegExp(r'(?:https?://|www\.)[^\s<>"]+', caseSensitive: false);
final _trailing = RegExp(r'[.,;:!?)\]}>]+$');

/// A link found in text, without trailing punctuation.
class FoundLink {
  const FoundLink(this.start, this.end, this.text);

  final int start;
  final int end;
  final String text;
}

List<FoundLink> findLinks(String text) => [
      for (final m in linkPattern.allMatches(text))
        () {
          final raw = m.group(0)!;
          final trail = _trailing.firstMatch(raw)?.group(0) ?? '';
          final clean = raw.substring(0, raw.length - trail.length);
          return FoundLink(m.start, m.start + clean.length, clean);
        }(),
    ];

/// Turns user input like "example.com" or "www.x.com" into an http(s) URI.
/// Returns null for anything that isn't a web address (e.g. "file:", "javascript:").
Uri? toWebUri(String input) {
  var s = input.trim();
  if (s.isEmpty) return null;
  if (!RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false).hasMatch(s)) s = 'https://$s';
  final uri = Uri.tryParse(s);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
    return null;
  }
  return uri;
}

/// Opens [link] in the default browser. Returns false if it isn't a valid
/// web address or no browser could open it.
Future<bool> openLink(String link) async {
  final uri = toWebUri(link);
  if (uri == null) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// Text where web addresses are clickable and open in the browser.
class LinkifiedText extends StatefulWidget {
  const LinkifiedText(this.text, {super.key, this.style, this.maxLines, this.selectable = false});

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final bool selectable;

  @override
  State<LinkifiedText> createState() => _LinkifiedTextState();
}

class _LinkifiedTextState extends State<LinkifiedText> {
  final _recognizers = <TapGestureRecognizer>[];

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final theme = Theme.of(context);
    final base = widget.style ?? DefaultTextStyle.of(context).style;
    final linkStyle = base.copyWith(
      color: theme.colorScheme.primary,
      decoration: TextDecoration.underline,
      decorationColor: theme.colorScheme.primary,
    );
    final text = widget.text;
    final spans = <InlineSpan>[];
    var last = 0;
    for (final l in findLinks(text)) {
      if (l.start > last) spans.add(TextSpan(text: text.substring(last, l.start)));
      final r = TapGestureRecognizer()
        ..onTap = () async {
          final ok = await openLink(l.text);
          if (!ok && mounted) {
            ScaffoldMessenger.of(this.context)
                .showSnackBar(const SnackBar(content: Text('Could not open this link.')));
          }
        };
      _recognizers.add(r);
      spans.add(TextSpan(
        text: l.text,
        style: linkStyle,
        recognizer: r,
        mouseCursor: SystemMouseCursors.click,
      ));
      last = l.end;
    }
    if (last < text.length) spans.add(TextSpan(text: text.substring(last)));
    final span = TextSpan(style: base, children: spans);
    if (widget.selectable) return SelectableText.rich(span, maxLines: widget.maxLines);
    return Text.rich(
      span,
      maxLines: widget.maxLines,
      overflow: widget.maxLines == null ? null : TextOverflow.ellipsis,
    );
  }
}
