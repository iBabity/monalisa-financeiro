import 'package:flutter/material.dart' as material;
import 'package:flutter/material.dart' hide Text, InputDecoration;

/// Padrão visual do Monalisa: todo texto escrito na tela aparece em CAIXA ALTA,
/// menos o texto dos botões (e dos itens de menu), que fica como foi escrito.
///
/// As telas importam `material.dart` com `hide Text, InputDecoration` e usam o
/// [Text] e o [InputDecoration] daqui, que convertem o texto ao desenhar. Assim
/// dados antigos gravados em minúsculas também aparecem em maiúsculas, sem
/// precisar reescrever o banco.

final _keepCaseToken = RegExp(
  r'''(?:https?://|www\.)[^\s]+|[^\s@<>()"']+@[^\s@<>()"']+''',
  caseSensitive: false,
);

/// Converte para maiúsculas, mas preserva e-mails e endereços (URLs).
String caps(String text) {
  if (!text.contains('@') && !text.contains('://') && !text.contains('www.')) {
    return text.toUpperCase();
  }
  final out = StringBuffer();
  var last = 0;
  for (final match in _keepCaseToken.allMatches(text)) {
    out.write(text.substring(last, match.start).toUpperCase());
    out.write(match.group(0));
    last = match.end;
  }
  out.write(text.substring(last).toUpperCase());
  return out.toString();
}

String? capsOrNull(String? text) => text == null ? null : caps(text);

/// Mantém o texto como foi escrito (sem caixa alta) em tudo que estiver dentro.
class KeepCase extends StatelessWidget {
  final Widget child;
  const KeepCase({super.key, required this.child});

  @override
  Widget build(BuildContext context) => child;
}

bool _keepsCase(BuildContext context) {
  var keep = false;
  var depth = 0;
  context.visitAncestorElements((element) {
    final widget = element.widget;
    if (widget is KeepCase ||
        widget is ButtonStyleButton ||
        widget is FloatingActionButton ||
        widget is SegmentedButton ||
        widget is PopupMenuEntry ||
        widget is MenuItemButton ||
        widget is SubmenuButton) {
      keep = true;
      return false;
    }
    // Botões ficam perto do próprio texto; não precisa subir a tela toda.
    if (widget is Scaffold || widget is Dialog || ++depth > 40) return false;
    return true;
  });
  return keep;
}

/// [material.Text] que aparece em CAIXA ALTA, exceto dentro de botões.
class Text extends material.Text {
  const Text(
    super.data, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
    super.textDirection,
    super.locale,
    super.softWrap,
    super.overflow,
    super.textScaler,
    super.maxLines,
    super.semanticsLabel,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.selectionColor,
  });

  @override
  Widget build(BuildContext context) {
    final text = data;
    if (text == null || _keepsCase(context)) return super.build(context);
    final upper = caps(text);
    if (upper == text) return super.build(context);
    return material.Text(
      upper,
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
  }
}

/// [material.InputDecoration] com rótulo, dica, ajuda e erro em CAIXA ALTA.
class InputDecoration extends material.InputDecoration {
  const InputDecoration({
    super.icon,
    super.labelText,
    super.labelStyle,
    super.floatingLabelBehavior,
    super.helperText,
    super.helperMaxLines,
    super.hintText,
    super.hintStyle,
    super.errorText,
    super.errorMaxLines,
    super.isDense,
    super.contentPadding,
    super.prefixIcon,
    super.prefixText,
    super.suffixIcon,
    super.suffixText,
    super.suffixIconConstraints,
    super.counterText,
    super.filled,
    super.fillColor,
    super.border,
    super.enabledBorder,
    super.focusedBorder,
  });

  @override
  String? get labelText => capsOrNull(super.labelText);
  @override
  String? get helperText => capsOrNull(super.helperText);
  @override
  String? get hintText => capsOrNull(super.hintText);
  @override
  String? get errorText => capsOrNull(super.errorText);
  @override
  String? get prefixText => capsOrNull(super.prefixText);
  @override
  String? get suffixText => capsOrNull(super.suffixText);
}

/// Texto que fica exatamente como foi escrito (ex.: a marca "monalisa").
typedef PlainText = material.Text;
