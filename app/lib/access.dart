import 'dart:async';

import 'package:flutter/material.dart' hide Text, InputDecoration;
import 'package:flutter/services.dart';

import 'caps.dart';
import 'entry_form.dart';
import 'finance.dart';
import 'app_version.dart';
import 'daily_session.dart';

const _teal = Color(0xFF073F43);
const _cream = Color(0xFFF7F2EA);

typedef WorkspaceBuilder = Widget Function(
  FinanceApi api,
  RecordData user,
  int companyId,
  RecordData license,
  VoidCallback logout,
);

class AccessGate extends StatefulWidget {
  final WorkspaceBuilder builder;
  const AccessGate({super.key, required this.builder});

  @override
  State<AccessGate> createState() => _AccessGateState();
}

class _AccessGateState extends State<AccessGate> {
  final api = FinanceApi();
  final name = TextEditingController();
  final username = TextEditingController();
  final pin = TextEditingController();
  final confirmPin = TextEditingController();
  final activationKey = TextEditingController();
  bool loading = true;
  bool busy = false;
  bool needsSetup = false;
  bool noLogin = false;
  bool dailyLogin = false;
  Timer? dailyTimer;
  String? authenticatedDay;
  bool changingLicense = false;
  bool hidePin = true;
  bool darkMode = false;
  double fontScale = 1;
  String? error;
  RecordData? user;
  RecordData license = {};
  List<RecordData> companies = [];
  int? selectedCompany;

  bool get creatingAdministrator => needsSetup;

  @override
  void initState() {
    super.initState();
    api.onUnauthorized = expireDailyAccess;
    dailyTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (dailyLogin &&
          user != null &&
          authenticatedDay != iso(DateTime.now())) {
        expireDailyAccess();
      }
    });
    checkSetup();
  }

  @override
  void dispose() {
    dailyTimer?.cancel();
    name.dispose();
    username.dispose();
    pin.dispose();
    confirmPin.dispose();
    activationKey.dispose();
    api.client.close();
    super.dispose();
  }

  Future<void> checkSetup() async {
    try {
      final licenseResult = RecordData.from(
        await api.request('/license/status'),
      );
      if (mounted) license = licenseResult;
      final licenseStatus = '${licenseResult['status']}';
      if (licenseStatus == 'activation_required' ||
          licenseStatus == 'blocked') {
        if (mounted) setState(() => loading = false);
        return;
      }
      if (licenseResult['restartRequired'] == true) {
        if (mounted) setState(() => loading = false);
        return;
      }
      final result = await api.request('/auth/bootstrap');
      dailyLogin = result['dailyLogin'] == true;
      license['personalAccess'] = dailyLogin;
      if (result['noLogin'] == true) {
        noLogin = true;
        await enterLocalAccess();
        return;
      }
      noLogin = false;
      if (dailyLogin && result['needsSetup'] != true) {
        final savedToken = readDailySession();
        if (savedToken != null) {
          api.token = savedToken;
          try {
            final authenticated = RecordData.from(
              await api.request('/auth/me'),
            );
            final available = (authenticated['companies'] as List)
                .map((item) => RecordData.from(item))
                .toList();
            if (!mounted) return;
            setState(() {
              user = authenticated;
              companies = available;
              selectedCompany = available.length == 1
                  ? available.first['id']
                  : null;
              authenticatedDay = iso(DateTime.now());
              loading = false;
              error = null;
            });
            return;
          } catch (_) {
            api.token = null;
            writeDailySession(null);
          }
        }
      }
      if (mounted) {
        setState(() {
          needsSetup = result['needsSetup'] == true;
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = cleanError(e);
          loading = false;
        });
      }
    }
  }

  Future<void> enterLocalAccess() async {
    final result = await api.request('/auth/local', {});
    api.token = result['token'];
    final authenticated = RecordData.from(result['user']);
    final available = (authenticated['companies'] as List)
        .map((item) => RecordData.from(item))
        .toList();
    if (!mounted) return;
    setState(() {
      user = authenticated;
      companies = available;
      selectedCompany = available.length == 1 ? available.first['id'] : null;
      needsSetup = false;
      loading = false;
      busy = false;
      error = null;
    });
  }

  void expireDailyAccess() {
    if (!dailyLogin || !mounted) return;
    api.token = null;
    writeDailySession(null);
    setState(() {
      user = null;
      companies = [];
      selectedCompany = null;
      authenticatedDay = null;
      pin.clear();
      error = 'ENTRE COM SEU USUÁRIO E SENHA PARA CONTINUAR.';
    });
  }

  Future<void> activateLicense() async {
    if (busy) return;
    final key = activationKey.text.trim().toUpperCase();
    if (key.isEmpty) {
      setState(() => error = 'INFORME A CHAVE DE ATIVAÇÃO.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      license = RecordData.from(
        await api.request('/license/activate', {'activationKey': key}),
      );
      activationKey.clear();
      if (!mounted) return;
      setState(() {
        busy = false;
        loading = true;
      });
      await checkSetup();
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = cleanError(e);
        });
      }
    }
  }

  Future<void> changeCurrentLicense() async {
    if (busy) return;
    final key = activationKey.text.trim().toUpperCase();
    if (key.isEmpty) {
      setState(() => error = 'INFORME A NOVA CHAVE DE ATIVAÇÃO.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final changed = RecordData.from(
        await api.request('/license/change', {'activationKey': key}),
      );
      activationKey.clear();
      if (!mounted) return;
      setState(() {
        license = changed;
        changingLicense = false;
        busy = false;
        loading = changed['restartRequired'] != true;
      });
      if (changed['restartRequired'] != true) await checkSetup();
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = cleanError(e);
        });
      }
    }
  }

  Future<void> refreshLicenseAndSetup() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final refreshed = RecordData.from(
        await api.request('/license/refresh', {}),
      );
      if (!mounted) return;
      setState(() {
        license = refreshed;
        busy = false;
        loading = refreshed['restartRequired'] != true;
      });
      if (refreshed['restartRequired'] != true) await checkSetup();
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = cleanError(e);
        });
      }
    }
  }

  String cleanError(Object value) =>
      value.toString().replaceFirst('Exception: ', '');

  Future<void> submit() async {
    if (busy) return;
    final cleanUser = username.text.trim();
    final cleanPin = pin.text.trim();
    if (creatingAdministrator && name.text.trim().isEmpty) {
      setState(() => error = 'INFORME O NOME DO ADMINISTRADOR GERAL.');
      return;
    }
    if (cleanUser.length < 3) {
      setState(() => error = 'INFORME UM USUÁRIO COM PELO MENOS 3 CARACTERES.');
      return;
    }
    if (!RegExp(r'^\d{6,12}$').hasMatch(cleanPin)) {
      setState(() => error = 'O PIN DEVE CONTER DE 6 A 12 NÚMEROS.');
      return;
    }
    if (creatingAdministrator && cleanPin != confirmPin.text.trim()) {
      setState(() => error = 'OS DOIS PINs PRECISAM SER IGUAIS.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await api.request(
        creatingAdministrator ? '/auth/bootstrap' : '/auth/login',
        {
          if (creatingAdministrator) 'name': name.text.trim(),
          'username': cleanUser,
          'pin': cleanPin,
        },
      );
      api.token = result['token'];
      authenticatedDay = iso(DateTime.now());
      if (dailyLogin) writeDailySession(api.token);
      final authenticated = RecordData.from(result['user']);
      final available = (authenticated['companies'] as List)
          .map((item) => RecordData.from(item))
          .toList();
      if (!mounted) return;
      setState(() {
        user = authenticated;
        companies = available;
        selectedCompany = available.length == 1 ? available.first['id'] : null;
        busy = false;
        pin.clear();
        confirmPin.clear();
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          error = cleanError(e);
          busy = false;
        });
      }
    }
  }

  Future<void> logout() async {
    writeDailySession(null);
    try {
      await api.request('/auth/logout', {});
    } catch (error, stackTrace) {
      debugPrint('Falha ao encerrar a sessão remota: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
    if (!mounted) return;
    api.token = null;
    setState(() {
      user = null;
      companies = [];
      selectedCompany = null;
      error = null;
      needsSetup = false;
      username.clear();
      pin.clear();
    });
    if (noLogin) {
      setState(() => loading = true);
      await checkSetup();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (license['status'] == 'activation_required' ||
        license['status'] == 'blocked') {
      return licenseScreen();
    }
    if (license['restartRequired'] == true) return networkRestartScreen();
    if (license['isSecondary'] == true &&
        license['networkConfigured'] != true) {
      return secondaryConnectionScreen();
    }
    if (user != null && selectedCompany != null) {
      return widget.builder(api, user!, selectedCompany!, license, logout);
    }
    return Theme(
      data: darkMode
          ? ThemeData.dark(useMaterial3: true).copyWith(
              colorScheme: ColorScheme.fromSeed(
                seedColor: _teal,
                brightness: Brightness.dark,
              ),
            )
          : Theme.of(context),
      child: MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(fontScale)),
        child: user == null ? accessScreen() : companyScreen(),
      ),
    );
  }

  Widget licenseScreen() {
    final blocked = license['status'] == 'blocked';
    return Scaffold(
      backgroundColor: darkMode ? const Color(0xFF111817) : _cream,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 470),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(34),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const PlainText(
                      'monalisa',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _teal,
                        fontSize: 34,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Text(
                      'F I N A N C E I R O',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Color(0xFFB85B11),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 28),
                    Icon(
                      blocked
                          ? Icons.lock_person_outlined
                          : Icons.verified_user_outlined,
                      size: 45,
                      color: blocked ? Colors.redAccent : _teal,
                    ),
                    const SizedBox(height: 18),
                    Text(
                      blocked
                          ? 'ACESSO TEMPORARIAMENTE BLOQUEADO'
                          : 'ATIVAR ESTA INSTALAÇÃO',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      '${license['message'] ?? ''}',
                      textAlign: TextAlign.center,
                    ),
                    if (!blocked) ...[
                      const SizedBox(height: 24),
                      TextField(
                        controller: activationKey,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [UpperCaseTextFormatter()],
                        decoration: const InputDecoration(
                          labelText: 'CHAVE DE ATIVAÇÃO',
                          prefixIcon: Icon(Icons.key_outlined),
                        ),
                        onSubmitted: (_) => activateLicense(),
                      ),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: busy ? null : activateLicense,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('ATIVAR SISTEMA'),
                      ),
                    ],
                    if (error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.redAccent),
                      ),
                    ],
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () async {
                              setState(() {
                                loading = true;
                                error = null;
                              });
                              await checkSetup();
                            },
                      icon: const Icon(Icons.refresh),
                      label: const Text('VERIFICAR NOVAMENTE'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget networkRestartScreen() => Scaffold(
    backgroundColor: darkMode ? const Color(0xFF111817) : _cream,
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(34),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.devices_outlined, size: 48, color: _teal),
                  const SizedBox(height: 18),
                  const Text(
                    'SEGUNDA MÁQUINA IDENTIFICADA',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'A CONEXÃO COM A MÁQUINA PRINCIPAL FOI CONFIGURADA. FECHE E ABRA NOVAMENTE O FINANCEIRO PARA CARREGAR OS USUÁRIOS E OS DADOS JÁ CADASTRADOS.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    onPressed: () => SystemNavigator.pop(),
                    icon: const Icon(Icons.power_settings_new),
                    label: const Text('FECHAR PARA APLICAR'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget secondaryConnectionScreen() => Scaffold(
    backgroundColor: darkMode ? const Color(0xFF111817) : _cream,
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(34),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.lan_outlined, size: 48, color: _teal),
                  const SizedBox(height: 18),
                  const Text(
                    'CONECTAR À MÁQUINA PRINCIPAL',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'ESTA LICENÇA PERTENCE À SEGUNDA MÁQUINA. O ADMINISTRADOR GERAL E OS DEMAIS USUÁRIOS DEVEM VIR DA MÁQUINA PRINCIPAL; NÃO SERÁ CRIADO OUTRO CADASTRO LOCAL.',
                    textAlign: TextAlign.center,
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.redAccent),
                    ),
                  ],
                  const SizedBox(height: 22),
                  FilledButton.icon(
                    onPressed: busy ? null : refreshLicenseAndSetup,
                    icon: busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync),
                    label: const Text('BUSCAR MÁQUINA PRINCIPAL'),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => setState(
                            () => changingLicense = !changingLicense,
                          ),
                    icon: const Icon(Icons.key_outlined),
                    label: const Text('TROCAR LICENÇA'),
                  ),
                  if (changingLicense) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: activationKey,
                      textCapitalization: TextCapitalization.characters,
                      inputFormatters: [UpperCaseTextFormatter()],
                      decoration: const InputDecoration(
                        labelText: 'NOVA CHAVE DE ATIVAÇÃO',
                        prefixIcon: Icon(Icons.vpn_key),
                      ),
                      onSubmitted: (_) => changeCurrentLicense(),
                    ),
                    const SizedBox(height: 10),
                    FilledButton(
                      onPressed: busy ? null : changeCurrentLicense,
                      child: const Text('CONFIRMAR NOVA LICENÇA'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget accessScreen() => Scaffold(
    backgroundColor: darkMode ? const Color(0xFF111817) : _cream,
    body: Stack(
      children: [
        Positioned.fill(
          child: Row(
            children: [
              if (MediaQuery.sizeOf(context).width >= 850)
                Expanded(
                  flex: 5,
                  child: Container(
                    color: _teal,
                    padding: const EdgeInsets.all(54),
                    child: const Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PlainText(
                          'monalisa',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 54,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -2,
                          ),
                        ),
                        Text(
                          'F I N A N C E I R O',
                          style: TextStyle(
                            color: Color(0xFFFFB651),
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        SizedBox(height: 42),
                        Text(
                          'MAIS CONTROLE.\nMAIS ESPAÇO PARA CRESCER.',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            height: 1.12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        SizedBox(height: 16),
                        Text(
                          'CONTAS A PAGAR E A RECEBER EM UM AMBIENTE SEGURO PARA TODAS AS LOJAS.',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                flex: 6,
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(32),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 430),
                      child: Card(
                        elevation: 0,
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (MediaQuery.sizeOf(context).width < 850) ...[
                                const PlainText(
                                  'monalisa',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: _teal,
                                    fontSize: 34,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -1.5,
                                  ),
                                ),
                                const Text(
                                  'F I N A N C E I R O',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Color(0xFFB85B11),
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 22),
                              ],
                              Icon(
                                creatingAdministrator
                                    ? Icons.admin_panel_settings_outlined
                                    : Icons.lock_outline,
                                color: _teal,
                                size: 34,
                              ),
                              const SizedBox(height: 18),
                              Text(
                                creatingAdministrator
                                    ? (dailyLogin
                                          ? 'CRIAR MEU ACESSO'
                                          : 'CRIAR ADMINISTRADOR GERAL')
                                    : 'ENTRAR NO FINANCEIRO',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                creatingAdministrator
                                    ? (dailyLogin
                                          ? 'ESCOLHA SEU USUÁRIO E SENHA. SEUS LANÇAMENTOS E SALDOS SERÃO MANTIDOS.'
                                          : 'ESTE SERÁ O ACESSO RESPONSÁVEL POR TODAS AS EMPRESAS E LOJAS DESTA INSTALAÇÃO.')
                                    : (dailyLogin
                                          ? 'ENTRE COM SEU USUÁRIO E SENHA. O ACESSO VALE ATÉ O FIM DO DIA.'
                                          : 'USE SEU USUÁRIO E SENHA PESSOAL.'),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'VERSÃO $appVersion',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: .4,
                                ),
                              ),
                              const SizedBox(height: 26),
                              ...[
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .surfaceContainerHighest
                                        .withValues(alpha: .45),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        (license['showcase'] == true ||
                                                license['independent'] == true)
                                            ? 'ACESSO PESSOAL NESTE COMPUTADOR'
                                            : 'LICENÇA ATUAL: ${license['company'] ?? 'NÃO IDENTIFICADA'}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      if ((license['showcase'] == true ||
                                          license['independent'] == true)) ...[
                                        const SizedBox(height: 6),
                                        Text(
                                          'SEUS DADOS CONTINUAM SALVOS NESTA MÁQUINA.',
                                          style: TextStyle(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ] else ...[
                                        const SizedBox(height: 8),
                                        OutlinedButton.icon(
                                          onPressed: busy
                                              ? null
                                              : () => setState(() {
                                                  changingLicense =
                                                      !changingLicense;
                                                  error = null;
                                                }),
                                          icon: const Icon(Icons.key_outlined),
                                          label: const Text(
                                            'TROCAR LICENÇA DESTA MÁQUINA',
                                          ),
                                        ),
                                      ],
                                      if (license['showcase'] != true &&
                                          license['independent'] != true &&
                                          changingLicense) ...[
                                        const SizedBox(height: 12),
                                        TextField(
                                          controller: activationKey,
                                          textCapitalization:
                                              TextCapitalization.characters,
                                          inputFormatters: [
                                            UpperCaseTextFormatter(),
                                          ],
                                          decoration: const InputDecoration(
                                            labelText: 'NOVA CHAVE DE ATIVAÇÃO',
                                            prefixIcon: Icon(Icons.vpn_key),
                                          ),
                                          onSubmitted: (_) =>
                                              changeCurrentLicense(),
                                        ),
                                        const SizedBox(height: 10),
                                        FilledButton.icon(
                                          onPressed: busy
                                              ? null
                                              : changeCurrentLicense,
                                          icon: const Icon(
                                            Icons.sync_alt_outlined,
                                          ),
                                          label: const Text(
                                            'CONFIRMAR NOVA LICENÇA',
                                          ),
                                        ),
                                        const SizedBox(height: 6),
                                        const Text(
                                          'SE ESTA FOR A LICENÇA DA SEGUNDA MÁQUINA, O SISTEMA BUSCARÁ OS USUÁRIOS DA MÁQUINA PRINCIPAL.',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(fontSize: 10),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 18),
                              ],
                              if (creatingAdministrator) ...[
                                TextField(
                                  controller: name,
                                  textCapitalization:
                                      TextCapitalization.characters,
                                  inputFormatters: [UpperCaseTextFormatter()],
                                  decoration: const InputDecoration(
                                    labelText: 'NOME COMPLETO',
                                    prefixIcon: Icon(Icons.person_outline),
                                  ),
                                ),
                                const SizedBox(height: 14),
                              ],
                              TextField(
                                controller: username,
                                textCapitalization:
                                    TextCapitalization.characters,
                                inputFormatters: [UpperCaseTextFormatter()],
                                decoration: const InputDecoration(
                                  labelText: 'USUÁRIO',
                                  prefixIcon: Icon(Icons.badge_outlined),
                                  hintText: 'EX.: MARIA.GERENTE',
                                ),
                              ),
                              const SizedBox(height: 14),
                              TextField(
                                controller: pin,
                                obscureText: hidePin,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly,
                                  LengthLimitingTextInputFormatter(12),
                                ],
                                onSubmitted: (_) => submit(),
                                decoration: InputDecoration(
                                  labelText: creatingAdministrator
                                      ? 'CRIE SUA SENHA NUMÉRICA'
                                      : 'SENHA',
                                  helperText: 'DE 6 A 12 NÚMEROS',
                                  prefixIcon: const Icon(Icons.pin_outlined),
                                  suffixIcon: IconButton(
                                    onPressed: () =>
                                        setState(() => hidePin = !hidePin),
                                    icon: Icon(
                                      hidePin
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                    ),
                                  ),
                                ),
                              ),
                              if (creatingAdministrator) ...[
                                const SizedBox(height: 14),
                                TextField(
                                  controller: confirmPin,
                                  obscureText: hidePin,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                    LengthLimitingTextInputFormatter(12),
                                  ],
                                  onSubmitted: (_) => submit(),
                                  decoration: const InputDecoration(
                                    labelText: 'CONFIRME SUA SENHA',
                                    prefixIcon: Icon(
                                      Icons.verified_user_outlined,
                                    ),
                                  ),
                                ),
                              ],
                              if (error != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 14),
                                  child: Text(
                                    error!,
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 22),
                              FilledButton.icon(
                                onPressed: busy ? null : submit,
                                icon: busy
                                    ? const SizedBox.square(
                                        dimension: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.login),
                                label: Text(
                                  creatingAdministrator
                                      ? 'CRIAR E ENTRAR'
                                      : 'ENTRAR',
                                ),
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'DADOS SALVOS NESTA MÁQUINA • ACESSO LOCAL',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Positioned(
          right: 20,
          top: 16,
          child: Row(
            children: [
              IconButton(
                tooltip: 'DIMINUIR LETRAS',
                onPressed: fontScale <= .9
                    ? null
                    : () => setState(() => fontScale -= .1),
                icon: const Icon(Icons.text_decrease),
              ),
              Text('${(fontScale * 100).round()}%'),
              IconButton(
                tooltip: 'AUMENTAR LETRAS',
                onPressed: fontScale >= 1.4
                    ? null
                    : () => setState(() => fontScale += .1),
                icon: const Icon(Icons.text_increase),
              ),
              IconButton(
                tooltip: darkMode ? 'USAR MODO CLARO' : 'USAR MODO ESCURO',
                onPressed: () => setState(() => darkMode = !darkMode),
                icon: Icon(
                  darkMode
                      ? Icons.light_mode_outlined
                      : Icons.dark_mode_outlined,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget companyScreen() => Scaffold(
    appBar: AppBar(
      title: const Text('ESCOLHA A EMPRESA'),
      actions: [
        TextButton.icon(
          onPressed: logout,
          icon: const Icon(Icons.logout),
          label: const Text('SAIR'),
        ),
        const SizedBox(width: 16),
      ],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'OLÁ, ${user!['name']}',
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w700,
                  color: _teal,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                user!['globalAdmin'] == true
                    ? 'ADMINISTRADOR GERAL • ACESSO A TODAS AS LOJAS'
                    : 'SELECIONE UMA DAS EMPRESAS LIBERADAS PARA O SEU ACESSO.',
              ),
              const SizedBox(height: 26),
              if (companies.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'NENHUMA EMPRESA ESTÁ DISPONÍVEL PARA ESTE ACESSO.',
                    ),
                  ),
                )
              else
                Expanded(
                  child: GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 380,
                          mainAxisExtent: 150,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 16,
                        ),
                    itemCount: companies.length,
                    itemBuilder: (_, index) {
                      final item = companies[index];
                      return Card(
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () =>
                              setState(() => selectedCompany = item['id']),
                          child: Padding(
                            padding: const EdgeInsets.all(20),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.storefront_outlined,
                                  color: _teal,
                                ),
                                const Spacer(),
                                Text(
                                  item['name'],
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  cnpjLabel(item['cnpj']),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}
