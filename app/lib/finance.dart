import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

typedef RecordData = Map<String, dynamic>;
const apiBase = String.fromEnvironment(
  'API_URL',
  defaultValue: 'http://127.0.0.1:5187',
);
const hostedWebApi = String.fromEnvironment('WEB_API_URL');
String resolveFinanceServiceOrigin({
  required bool isWeb,
  required Uri pageOrigin,
  String hostedApi = hostedWebApi,
}) {
  if (!isWeb) return apiBase;

  // A compilação usada pelo endereço pessoal informa a API local via
  // WEB_API_URL. Em uma instalação local ou pela rede, porém, a API deve ser
  // sempre o próprio endereço aberto pelo usuário — nunca o 127.0.0.1 do PC
  // que está acessando pelo navegador.
  final isHostedPersonalSite =
      pageOrigin.scheme == 'https' && hostedApi.isNotEmpty;
  return isHostedPersonalSite ? hostedApi : pageOrigin.origin;
}

String get financeServiceOrigin => resolveFinanceServiceOrigin(
      isWeb: kIsWeb,
      pageOrigin: Uri.base,
    );
String money(num cents) =>
    NumberFormat.currency(locale: 'pt_BR', symbol: 'R\$').format(cents / 100);
String iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String dateLabel(String d) =>
    DateFormat('dd/MM/yyyy').format(DateTime.parse(d));
String cnpjLabel(Object? value) {
  final original = (value ?? '').toString();
  final raw = original.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  if (raw.length != 14) return original;
  return '${raw.substring(0, 2)}.${raw.substring(2, 5)}.${raw.substring(5, 8)}/${raw.substring(8, 12)}-${raw.substring(12)}';
}

int parseMoney(String text) {
  var value = text.trim().replaceAll('R\$', '').replaceAll(' ', '');
  // Teclados móveis podem fornecer apenas ponto como separador decimal.
  if (!value.contains(',') && RegExp(r'^-?\d+\.\d{1,2}$').hasMatch(value)) {
    value = value.replaceAll('.', ',');
  }
  if (!RegExp(r'^-?(?:\d+|\d{1,3}(?:\.\d{3})+)(?:,\d{1,2})?$')
      .hasMatch(value)) {
    throw const FormatException('Informe o valor no formato 1.234,56.');
  }
  final parts = value.replaceAll('.', '').replaceAll('-', '').split(',');
  return (int.parse(parts[0]) * 100 +
          int.parse(parts.length == 1 ? '0' : parts[1].padRight(2, '0'))) *
      (value.startsWith('-') ? -1 : 1);
}

String inputMoney(num cents) =>
    (cents / 100).toStringAsFixed(2).replaceAll('.', ',');

List<int> scheduledAmounts(int amount, int count, {bool repeatEach = false}) {
  if (count < 1) throw const FormatException('Quantidade inválida.');
  if (repeatEach) return List<int>.filled(count, amount);
  return List<int>.generate(
    count,
    (i) => amount ~/ count + (i < amount % count ? 1 : 0),
  );
}

bool repeatsEachTitle(String mode) =>
    mode == 'monthly_repeat' ||
    mode == 'yearly_repeat' ||
    mode == 'weekly' ||
    mode == 'custom';

int generatedSeriesTotal(int amount, int count, String mode) =>
    repeatsEachTitle(mode) ? amount * count : amount;

Set<int> selectableTitleIds(Iterable<RecordData> titles) => titles
    .where((title) => title['cancelled'] == 0 && title['remaining'] > 0)
    .map<int>((title) => title['id'] as int)
    .toSet();

bool? selectAllState(Set<int> selectable, Set<int> selected) {
  final selectedVisible = selectable.where(selected.contains).length;
  if (selectedVisible == 0) return false;
  if (selectedVisible == selectable.length) return true;
  return null;
}

List<String> scheduledDues(
  String firstDue,
  int count, {
  int intervalDays = 0,
  int intervalMonths = 1,
}) {
  if (count < 1 ||
      intervalDays < 0 ||
      intervalDays > 365 ||
      ![1, 12].contains(intervalMonths) ||
      (intervalDays > 0 && intervalMonths != 1)) {
    throw const FormatException('Configuração de repetição inválida.');
  }
  final first = DateTime.parse(firstDue);
  return List<String>.generate(count, (i) {
    if (intervalDays > 0) {
      return iso(first.add(Duration(days: i * intervalDays)));
    }
    final month = DateTime(first.year, first.month + i * intervalMonths, 1);
    final lastDay = DateTime(month.year, month.month + 1, 0).day;
    return iso(
      DateTime(
        month.year,
        month.month,
        first.day > lastDay ? lastDay : first.day,
      ),
    );
  });
}

String status(RecordData t) {
  if (t['cancelled'] == 1) return 'Cancelado';
  if (t['remaining'] == 0) {
    return t['kind'] == 'receivable' ? 'Recebido' : 'Pago';
  }
  if ((t['due'] as String).compareTo(iso(DateTime.now())) < 0) return 'Vencido';
  if (t['settled'] > 0) return 'Parcial';
  return 'Em aberto';
}

String historyDate(String value) {
  final parsed = DateTime.tryParse('${value.replaceFirst(' ', 'T')}Z');
  return parsed == null
      ? 'Data não disponível'
      : DateFormat('dd/MM/yyyy • HH:mm').format(parsed.toLocal());
}

String historyText(
  RecordData event,
  List<RecordData> titles,
  List<RecordData> accounts,
  List<RecordData> settlements,
) {
  RecordData? find(List<RecordData> rows, dynamic id) {
    for (final row in rows) {
      if (row['id'] == id) return row;
    }
    return null;
  }

  String account(dynamic id) =>
      find(accounts, id)?['name'] ?? 'conta financeira';
  String title(dynamic id) => find(titles, id)?['description'] ?? 'lançamento';
  try {
    final decoded = jsonDecode(event['detail'] as String);
    if (event['action'] == 'Cadastro de pessoa' && decoded is String) {
      return 'Cadastro de "$decoded" criado.';
    }
    if (decoded is! Map) return 'Operação registrada no sistema.';
    final d = Map<String, dynamic>.from(decoded);
    switch (event['action']) {
      case 'Cadastro de conta':
        return 'Conta "${d['Name']}" cadastrada com saldo inicial de ${money(d['Opening'])}.';
      case 'Lançamento':
        final count = d['Installments'] as int? ?? 1;
        final weekly = (d['InstallmentIntervalDays'] as int? ?? 0) == 7;
        final yearly = (d['InstallmentIntervalMonths'] as int? ?? 1) == 12;
        return '${d['Kind'] == 'payable' ? 'Conta a pagar' : 'Conta a receber'} "${d['Description']}" criada no valor ${count > 1 ? 'total ' : ''}de ${money(d['Amount'])}. ${count > 1
            ? weekly
                  ? '$count lançamentos a cada 7 dias, com primeiro vencimento'
                  : '$count parcelas ${yearly ? 'anuais' : 'mensais'}, com primeiro vencimento'
            : 'Vencimento'} em ${dateLabel(d['Due'])}.';
      case 'Baixa':
        final input = Map<String, dynamic>.from(d['input']);
        final payable = find(titles, d['titleId'])?['kind'] == 'payable';
        final cash =
            input['Principal'] +
            input['Interest'] +
            input['Penalty'] +
            (input['Additional'] ?? 0) -
            input['Discount'];
        final adjustments = <String>[
          if (input['Interest'] > 0) 'juros de ${money(input['Interest'])}',
          if (input['Penalty'] > 0) 'multa de ${money(input['Penalty'])}',
          if ((input['Additional'] ?? 0) > 0)
            'outros acréscimos de ${money(input['Additional'])}',
          if (input['Discount'] > 0) 'desconto de ${money(input['Discount'])}',
        ];
        return '${payable ? 'Pagamento' : 'Recebimento'} de ${money(cash)} registrado para "${title(d['titleId'])}" em ${dateLabel(input['Date'])}, na conta "${account(input['AccountId'])}". Valor do título liquidado: ${money(input['Principal'])}.${adjustments.isEmpty ? '' : ' Ajustes: ${adjustments.join(', ')}.'}';
      case 'Estorno':
        final settlement = find(settlements, d['settlementId']);
        final label = settlement == null
            ? 'lançamento'
            : title(settlement['titleId']);
        return 'A baixa de "$label" foi desfeita e ${d['adjustBalance'] == false ? 'o saldo da conta foi mantido' : 'o movimento da conta foi revertido'}. Motivo: ${d['reason']}';
      case 'Cancelamento':
        return 'O lançamento "${title(d['titleId'])}" foi cancelado e deixou de fazer parte dos valores em aberto. Motivo: ${d['reason']}';
      case 'Edição':
        return 'O lançamento "${d['description']}" foi atualizado para ${money(d['amount'])}, com vencimento em ${dateLabel(d['due'])}.';
      case 'Exclusão':
        return 'O lançamento "${d['description']}" foi excluído da lista. Motivo: ${d['reason']}';
      case 'Transferência':
        return '${money(d['Amount'])} transferidos da conta "${account(d['FromId'])}" para "${account(d['ToId'])}" em ${dateLabel(d['Date'])}.';
      case 'Ajuste de saldo':
        return 'Ajuste de ${money(d['Amount'])} na conta "${account(d['accountId'])}" em ${dateLabel(d['date'])}. Motivo: ${d['reason']}';
      case 'Duplicação':
        return 'O lançamento "${title(d['sourceId'])}" foi duplicado com vencimento em ${dateLabel(d['due'])}.';
      case 'Baixa em lote':
        return '${d['count']} títulos foram baixados em lote. Total movimentado: ${money(d['total'])}.';
      case 'Anexo incluído':
        return 'Arquivo "${d['name']}" anexado ao registro financeiro.';
      case 'Restauração de backup':
        return 'Backup "${d['arquivo']}" restaurado. Uma cópia anterior foi preservada.';
      default:
        return 'Operação registrada no sistema.';
    }
  } catch (_) {
    return 'Operação registrada. Os detalhes deste registro antigo não estão disponíveis para exibição.';
  }
}

class FinanceApi {
  final http.Client client = http.Client();
  String? token;
  VoidCallback? onUnauthorized;
  FinanceApi({this.token});
  Future<dynamic> request(String path, [RecordData? data]) async {
    final uri = Uri.parse('$financeServiceOrigin/api$path');
    final headers = <String, String>{
      if (data != null) 'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
    final response =
        await (data == null
                ? client.get(uri, headers: headers)
                : client.post(uri, headers: headers, body: jsonEncode(data)))
            .timeout(
              Duration(seconds: path.contains('/open-finance/') ? 90 : 15),
            );
    dynamic body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      if (response.statusCode >= 500) {
        throw Exception(
          'O serviço local encontrou um erro ao concluir a operação. Feche e abra o Monalisa Financeiro e tente novamente.',
        );
      }
      throw Exception('O serviço local devolveu uma resposta inválida.');
    }
    if (response.statusCode >= 400) {
      if (response.statusCode == 401) onUnauthorized?.call();
      throw Exception(
        body is Map
            ? body['error'] ?? 'Operação recusada.'
            : 'Operação recusada.',
      );
    }
    return body;
  }
}

// Open balances belong to the planned account; completed titles to actual settlements.
bool titleMatchesAccount(
  RecordData title,
  Iterable<RecordData> settlements,
  String account,
) {
  if (account.isEmpty) return true;
  final actual = settlements
      .where((s) => s['titleId'] == title['id'] && s['reversed'] != 1)
      .toList();
  if ((title['remaining'] as num) <= 0 && actual.isNotEmpty) {
    return account != 'unassigned' &&
        actual.any((s) => '${s['accountId']}' == account);
  }
  final planned = title['plannedAccountId'];
  return account == 'unassigned' ? planned == null : '$planned' == account;
}
