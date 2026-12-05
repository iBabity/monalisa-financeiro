import 'package:flutter/material.dart' hide Text, InputDecoration;
import 'package:intl/intl.dart';

import 'caps.dart';
import 'finance.dart';
import 'form_support.dart';

/// Contas fixas de valor variável ("contas do mês"): a lista é cadastrada uma
/// vez e, em cada mês, o usuário só digita o valor que chegou em cada conta.
class FixedBillsDialog extends StatefulWidget {
  final FinanceApi api;
  final String base;
  final String initialMonth;
  final List<RecordData> plans;
  final List<RecordData> accounts;

  /// Recarrega os dados do sistema e devolve {fixedBills, titles} atualizados.
  final Future<RecordData> Function() reload;
  final RecordData initialData;

  const FixedBillsDialog({
    super.key,
    required this.api,
    required this.base,
    required this.initialMonth,
    required this.plans,
    required this.accounts,
    required this.reload,
    required this.initialData,
  });

  @override
  State<FixedBillsDialog> createState() => _FixedBillsDialogState();
}

class _FixedBillsDialogState extends State<FixedBillsDialog> {
  static const teal = Color(0xFF073F43);
  late String month = widget.initialMonth;
  late List<RecordData> bills = _list(widget.initialData['fixedBills']);
  late List<RecordData> titles = _list(widget.initialData['titles']);
  final Map<int, TextEditingController> amounts = {};
  final Map<int, TextEditingController> dues = {};
  bool busy = false;
  String? error;

  List<RecordData> _list(dynamic value) =>
      ((value ?? []) as List).map((e) => RecordData.from(e)).toList();

  @override
  void dispose() {
    for (final c in [...amounts.values, ...dues.values]) {
      c.dispose();
    }
    super.dispose();
  }

  DateTime get firstDay => DateTime.parse('$month-01');

  String monthLabel(String value) {
    final text = DateFormat(
      'MMMM/yyyy',
      'pt_BR',
    ).format(DateTime.parse('$value-01'));
    return text[0].toUpperCase() + text.substring(1);
  }

  String shiftMonth(int delta) {
    final d = firstDay;
    return iso(DateTime(d.year, d.month + delta, 1)).substring(0, 7);
  }

  String defaultDue(RecordData bill) {
    final d = firstDay;
    final last = DateTime(d.year, d.month + 1, 0).day;
    final day = (bill['dueDay'] as num).toInt().clamp(1, last);
    return iso(DateTime(d.year, d.month, day));
  }

  RecordData? launched(RecordData bill) {
    for (final t in titles) {
      if (t['fixedBillId'] == bill['id'] &&
          t['cancelled'] == 0 &&
          '${t['due']}'.startsWith(month)) {
        return t;
      }
    }
    return null;
  }

  /// Valor lançado no mês anterior ao exibido (ou o último lançamento conhecido).
  int? previousAmount(RecordData bill) {
    final previous = shiftMonth(-1);
    for (final t in titles) {
      if (t['fixedBillId'] == bill['id'] &&
          t['cancelled'] == 0 &&
          '${t['due']}'.startsWith(previous)) {
        return (t['amount'] as num).toInt();
      }
    }
    final last = bill['lastAmount'];
    final lastDue = '${bill['lastDue'] ?? ''}';
    return last is num && lastDue.compareTo(month) < 0 ? last.toInt() : null;
  }

  TextEditingController amountFor(RecordData bill) =>
      amounts.putIfAbsent(bill['id'] as int, TextEditingController.new);

  TextEditingController dueFor(RecordData bill) => dues.putIfAbsent(
    bill['id'] as int,
    () => TextEditingController(text: dateLabel(defaultDue(bill))),
  );

  void changeMonth(int delta) => setState(() {
    month = shiftMonth(delta);
    for (final c in [...amounts.values, ...dues.values]) {
      c.dispose();
    }
    amounts.clear();
    dues.clear();
    error = null;
  });

  Future<void> refresh() async {
    final data = await widget.reload();
    if (!mounted) return;
    setState(() {
      bills = _list(data['fixedBills']);
      titles = _list(data['titles']);
    });
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) {
        setState(
          () => error = e
              .toString()
              .replaceFirst('Exception: ', '')
              .replaceFirst('FormatException: ', ''),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String isoFromLabel(String label) {
    final parsed = DateFormat('dd/MM/yyyy').parseStrict(label.trim());
    return iso(parsed);
  }

  List<RecordData> filledItems() {
    final items = <RecordData>[];
    for (final bill in bills) {
      if (launched(bill) != null) continue;
      final text = amountFor(bill).text.trim();
      if (text.isEmpty) continue;
      final amount = parseMoney(text);
      if (amount <= 0) {
        throw FormatException(
          'Informe um valor maior que zero em ${bill['description']}.',
        );
      }
      String due;
      try {
        due = isoFromLabel(dueFor(bill).text);
      } catch (_) {
        throw FormatException(
          'Vencimento inválido em ${bill['description']}. Use dd/mm/aaaa.',
        );
      }
      items.add({'fixedBillId': bill['id'], 'amount': amount, 'due': due});
    }
    return items;
  }

  int get filledCount {
    var count = 0;
    for (final bill in bills) {
      if (launched(bill) == null &&
          (amounts[bill['id']]?.text.trim().isNotEmpty ?? false)) {
        count++;
      }
    }
    return count;
  }

  Future<void> launch() => run(() async {
    final items = filledItems();
    if (items.isEmpty) {
      throw const FormatException('Preencha o valor de ao menos uma conta.');
    }
    await widget.api.request('${widget.base}/fixed-bills/launch', {
      'month': month,
      'items': items,
    });
    for (final item in items) {
      amounts[item['fixedBillId']]?.clear();
    }
    await refresh();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            items.length == 1
                ? '1 conta lançada no Contas a Pagar.'
                : '${items.length} contas lançadas no Contas a Pagar.',
          ),
        ),
      );
    }
  });

  void copyPrevious() => setState(() {
    for (final bill in bills) {
      if (launched(bill) != null) continue;
      final previous = previousAmount(bill);
      final controller = amountFor(bill);
      if (previous != null && controller.text.trim().isEmpty) {
        controller.text = inputMoney(previous);
      }
    }
  });

  Future<void> addMany() async {
    final names = TextEditingController();
    final day = TextEditingController(text: '10');
    String category = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setLocal) => AlertDialog(
          title: const Text('Adicionar contas à lista'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Escreva uma conta por linha. Depois você pode ajustar o dia de vencimento de cada uma.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: names,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [UpperCaseTextFormatter()],
                  minLines: 6,
                  maxLines: 12,
                  decoration: const InputDecoration(
                    labelText: 'Contas',
                    hintText: 'ALUGUEL\nCONDOMÍNIO\nENERGIA\nGÁS',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: day,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Dia de vencimento padrão',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Plano de contas',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('CONTAS FIXAS'),
                    ),
                    ...widget.plans
                        .where((p) => p['kind'] == 'payable')
                        .map(
                          (p) => DropdownMenuItem(
                            value: '${p['name']}',
                            child: Text('${p['name']}'),
                          ),
                        ),
                  ],
                  onChanged: (v) => setLocal(() => category = v ?? ''),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Adicionar'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    await run(() async {
      final result = await widget.api.request(
        '${widget.base}/fixed-bills/bulk',
        {
          'descriptions': names.text.split('\n'),
          'dueDay': int.tryParse(day.text.trim()) ?? 0,
          'category': category,
        },
      );
      await refresh();
      final skipped = (result['skipped'] as num?)?.toInt() ?? 0;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${result['created']} conta(s) adicionada(s)'
              '${skipped > 0 ? '. $skipped já estava(m) na lista.' : '.'}',
            ),
          ),
        );
      }
    });
  }

  Future<void> edit(RecordData bill) async {
    final name = TextEditingController(text: '${bill['description']}');
    final day = TextEditingController(text: '${bill['dueDay']}');
    String category = '${bill['category']}';
    String account = bill['plannedAccountId'] == null
        ? ''
        : '${bill['plannedAccountId']}';
    final plans = widget.plans
        .where((p) => p['kind'] == 'payable')
        .map((p) => '${p['name']}')
        .toSet();
    plans.add('CONTAS FIXAS');
    plans.add(category);
    final action = await showDialog<String>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setLocal) => AlertDialog(
          title: const Text('Editar conta do mês'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [UpperCaseTextFormatter()],
                  decoration: const InputDecoration(labelText: 'Descrição'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: day,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Dia de vencimento',
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: category,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Plano de contas',
                  ),
                  items: (plans.toList()..sort())
                      .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                      .toList(),
                  onChanged: (v) => setLocal(() => category = v ?? category),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: account,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Conta financeira prevista',
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text('CONTA NÃO DEFINIDA'),
                    ),
                    ...widget.accounts.map(
                      (a) => DropdownMenuItem(
                        value: '${a['id']}',
                        child: Text('${a['name']}'),
                      ),
                    ),
                  ],
                  onChanged: (v) => setLocal(() => account = v ?? ''),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, 'delete'),
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: const Text('Tirar da lista'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, 'save'),
              child: const Text('Salvar'),
            ),
          ],
        ),
      ),
    );
    if (action == 'save') {
      await run(() async {
        await widget.api.request(
          '${widget.base}/fixed-bills/${bill['id']}/edit',
          {
            'description': name.text,
            'dueDay': int.tryParse(day.text.trim()) ?? 0,
            'category': category,
            'partyId': bill['partyId'],
            'plannedAccountId': int.tryParse(account),
            'paymentMethodId': bill['paymentMethodId'],
            'costCenter': bill['costCenter'] ?? '',
            'notes': bill['notes'] ?? '',
          },
        );
        dues.remove(bill['id'])?.dispose();
        await refresh();
      });
    } else if (action == 'delete') {
      await run(() async {
        await widget.api.request(
          '${widget.base}/fixed-bills/${bill['id']}/delete',
          {},
        );
        await refresh();
      });
    }
  }

  Widget row(RecordData bill) {
    final done = launched(bill);
    final previous = previousAmount(bill);
    final paid = done != null && (done['remaining'] as num) <= 0;
    return Container(
      color: done != null ? const Color(0xFFF3F8F7) : null,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${bill['description']}',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  'Vence dia ${'${bill['dueDay']}'.padLeft(2, '0')}'
                  '${bill['plannedAccountName'] != null ? ' • ${bill['plannedAccountName']}' : ''}',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              previous == null ? '—' : money(previous),
              style: const TextStyle(color: Colors.black54),
            ),
          ),
          Expanded(
            flex: 6,
            child: done != null
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFD8ECE6),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${paid ? 'PAGA' : 'LANÇADA'} • ${money(done['amount'])} • ${dateLabel('${done['due']}')}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0A5559),
                        ),
                      ),
                    ),
                  )
                : Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: amountFor(bill),
                          enabled: !busy,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            isDense: true,
                            labelText: 'Valor (R\$)',
                            floatingLabelBehavior: FloatingLabelBehavior.always,
                            hintText: previous == null
                                ? 'Ex.: 0,00'
                                : inputMoney(previous),
                            hintStyle: const TextStyle(color: Colors.black26),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: dueFor(bill),
                          enabled: !busy,
                          decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Vencimento',
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          IconButton(
            tooltip: 'Editar conta',
            onPressed: busy ? null : () => edit(bill),
            icon: const Icon(Icons.edit_outlined, size: 18),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final launchedCount = bills.where((b) => launched(b) != null).length;
    final filled = filledCount;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 12, 0),
      title: Row(
        children: [
          Expanded(
            child: Text(
              'Contas do mês • ${monthLabel(month)}',
              style: const TextStyle(color: teal, fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 820,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Digite o valor que chegou em cada conta. O valor em cinza é o do mês passado. '
              'Conta sem valor não é lançada, e você pode voltar aqui quando chegarem as outras.',
              style: TextStyle(fontSize: 13, color: Colors.black54),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Mês anterior',
                  onPressed: busy ? null : () => changeMonth(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Text(
                  monthLabel(month),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                IconButton(
                  tooltip: 'Próximo mês',
                  onPressed: busy ? null : () => changeMonth(1),
                  icon: const Icon(Icons.chevron_right),
                ),
                OutlinedButton.icon(
                  onPressed: busy ? null : addMany,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Adicionar contas à lista'),
                ),
                if (bills.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: busy ? null : copyPrevious,
                    icon: const Icon(Icons.content_copy, size: 16),
                    label: const Text('Copiar valores do mês passado'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(error!, style: const TextStyle(color: Colors.red)),
              ),
            if (bills.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 30),
                child: Text(
                  'Sua lista ainda está vazia. Clique em "Adicionar contas à lista" e escreva as contas que chegam todo mês, uma por linha.',
                  textAlign: TextAlign.center,
                ),
              )
            else ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    Expanded(flex: 5, child: Text('CONTA', style: _head)),
                    Expanded(flex: 3, child: Text('MÊS PASSADO', style: _head)),
                    Expanded(
                      flex: 6,
                      child: Text('VALOR DESTE MÊS', style: _head),
                    ),
                    SizedBox(width: 40),
                  ],
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: bills.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) => row(bills[i]),
                ),
              ),
            ],
          ],
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      actions: [
        Row(
          children: [
            Expanded(
              child: Text(
                '$launchedCount de ${bills.length} já lançada(s) • $filled preenchida(s) agora',
                style: const TextStyle(
                  color: teal,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            FilledButton.icon(
              onPressed: busy || filled == 0 ? null : launch,
              icon: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.playlist_add_check),
              label: const Text('Lançar contas preenchidas'),
            ),
          ],
        ),
      ],
    );
  }
}

const _head = TextStyle(
  fontSize: 11,
  fontWeight: FontWeight.w600,
  color: Colors.black54,
);
