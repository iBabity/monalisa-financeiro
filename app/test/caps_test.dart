import 'package:app/caps.dart';
import 'package:flutter/material.dart' hide Text, InputDecoration;
import 'package:flutter_test/flutter_test.dart';

String shown(WidgetTester tester, String original) {
  final outer = find.text(original);
  final inner = find.descendant(of: outer, matching: find.byType(RichText));
  return tester.widget<RichText>(inner.first).text.toPlainText();
}

void main() {
  test('caps preserva e-mails e endereços', () {
    expect(caps('Conta de água'), 'CONTA DE ÁGUA');
    expect(
      caps('Fale com Joao@Mercado.com ou http://192.168.18.52:5188/Painel'),
      'FALE COM Joao@Mercado.com OU http://192.168.18.52:5188/Painel',
    );
  });

  testWidgets('texto em caixa alta, botões e menu como estão', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              const Text('Contas do mês'),
              FilledButton(
                onPressed: () {},
                child: const Text('Lançar contas'),
              ),
              OutlinedButton.icon(
                onPressed: () {},
                icon: const Icon(Icons.add),
                label: const Text('Adicionar conta'),
              ),
              const KeepCase(child: Text('Visão geral')),
              const TextField(
                decoration: InputDecoration(labelText: 'Descrição'),
              ),
            ],
          ),
        ),
      ),
    );
    expect(shown(tester, 'Contas do mês'), 'CONTAS DO MÊS');
    expect(shown(tester, 'Lançar contas'), 'Lançar contas');
    expect(shown(tester, 'Adicionar conta'), 'Adicionar conta');
    expect(shown(tester, 'Visão geral'), 'Visão geral');
    expect(find.text('DESCRIÇÃO'), findsOneWidget);
  });
}
