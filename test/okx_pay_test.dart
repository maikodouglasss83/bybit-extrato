import 'package:bybit_extrato/app_state.dart';
import 'package:bybit_extrato/models.dart';
import 'package:bybit_extrato/services/avisos.dart';
import 'package:bybit_extrato/services/cloud_sync.dart';
import 'package:bybit_extrato/services/fx.dart';
import 'package:bybit_extrato/services/okx_pay.dart';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';

const _cofre = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

const _minha = '0x0507a508eeb0d815191ca7380a1d7c0dda04494c';

OkxTransfer _t(String id, double valor, {String? de, String? para, int dia = 9}) =>
    OkxTransfer(
      txId: id,
      time: DateTime(2026, 12, dia, 10),
      from: de ?? _minha,
      to: para ?? _minha,
      amount: valor,
      symbol: 'USDG',
    );

/// Transferências reais da carteira, como os prints do app da OKX explicam.
final _carteira = [
  _t('dep', 2.45, de: OkxPay.deposito, dia: 13),
  _t('netflix-dez', 0.18, para: OkxPay.cartao, dia: 11),
  _t('cash1', 1.365, de: OkxPay.cashback),
  _t('netflix', 4.60, para: OkxPay.cartao),
  _t('cash2', 8.635, de: OkxPay.cashback),
  _t('google', 17.27, para: OkxPay.cartao),
  _t('rend', 0.023898, de: OkxPay.rendimento, dia: 7),
];

class _Nuvem extends CloudSync {
  _Nuvem(this.lista);
  List<OkxTransfer> lista;
  String? pedido;
  final Map<String, dynamic> ajustes = {};

  @override
  bool get available => true;
  @override
  bool get signedIn => true;
  @override
  Future<List<OkxTransfer>> okxTransfers(String endereco) async {
    pedido = endereco;
    return lista;
  }

  @override
  Future<void> pushPreference(String chave, dynamic valor) async {
    ajustes[chave] = valor;
  }

  ({String endereco, Map<String, dynamic> inscricao})? aviso;
  @override
  Future<bool> avisoOkxAtivo() async => aviso != null;
  @override
  Future<void> salvarAvisoOkx(String endereco, Map<String, dynamic> inscricao) async =>
      aviso = (endereco: endereco, inscricao: inscricao);
  @override
  Future<void> trocarCarteiraDoAviso(String endereco) async =>
      aviso = (endereco: endereco, inscricao: aviso!.inscricao);
  @override
  Future<void> removerAvisoOkx() async => aviso = null;
}

class _Navegador implements AvisosDoNavegador {
  _Navegador(this.resposta);
  final String resposta;
  bool desativado = false;
  @override
  String situacao() => 'granted';
  @override
  Future<String> ativar(String chavePublica) async =>
      resposta.startsWith('{') ? resposta : throw Exception(resposta);
  @override
  Future<void> desativar() async => desativado = true;
}

Future<double> _saldoFalso(String _) async => 22.355019;

class _Cotacao extends FxService {
  @override
  Future<double?> usdToBrl() async => 5;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_cofre, (_) async => null);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_cofre, null);
  });

  group('Lançamentos a partir da blockchain', () {
    final lista =
        OkxPay.lancamentos(_carteira, carteira: _minha.toUpperCase(), usdBrl: 5);
    LedgerEntry porTx(String id) => lista.firstWhere((e) => e.txId == id);

    test('compra no cartão vira gasto em real', () {
      final google = porTx('google');
      expect(google.kind, LedgerKind.cardPurchase);
      expect(google.change, closeTo(-86.35, 1e-9));
      expect(google.coin, 'BRL');
      expect(google.note, OkxPay.nomePadrao);
    });

    test('cashback, rendimento e depósito têm cada um o seu tipo', () {
      expect(porTx('cash2').kind, LedgerKind.bonus);
      expect(porTx('cash2').change, closeTo(43.175, 1e-9));
      expect(porTx('rend').kind, LedgerKind.interest);
      final dep = porTx('dep');
      expect(dep.kind, LedgerKind.deposit);
      expect(dep.neutral, isTrue, reason: 'dinheiro do próprio bolso');
    });

    test('endereço desconhecido vira transferência', () {
      final outra = OkxPay.lancamentos(
        [_t('x', 3, para: '0x1111111111111111111111111111111111111111')],
        carteira: _minha,
        usdBrl: 5,
      ).single;
      expect(outra.kind, LedgerKind.transferOut);
    });

    test('saldo lê o USDG da carteira, com 6 casas', () async {
      String? pedido;
      final cliente = MockClient((req) async {
        pedido = req.body;
        return http.Response(
          jsonEncode({'jsonrpc': '2.0', 'id': 1, 'result': '0x${'1551c4b'.padLeft(64, '0')}'}),
          200,
        );
      });
      final saldo = await OkxPay.saldo(_minha, cliente: cliente);
      expect(saldo, closeTo(22.355019, 1e-9));
      expect(pedido, contains(OkxPay.tokenUsdg));
      expect(pedido, contains('0x70a08231${_minha.substring(2).padLeft(64, '0')}'));
    });

    test('valida o formato do endereço', () {
      expect(OkxPay.enderecoValido(_minha), isTrue);
      expect(OkxPay.enderecoValido('0x123'), isFalse);
      expect(OkxPay.enderecoValido('palavra palavra palavra'), isFalse);
    });
  });

  group('No app', () {
    Future<(AppState, _Nuvem)> conectado([List<OkxTransfer>? lista]) async {
      final nuvem = _Nuvem(lista ?? _carteira);
      final state = AppState(cloud: nuvem, fx: _Cotacao())..lerSaldoOkx = _saldoFalso;
      expect(await state.salvarCarteiraOkx(' ${_minha.toUpperCase()} '), isNull);
      return (state, nuvem);
    }

    test('conectar lê a carteira e põe as compras nos gastos', () async {
      final (state, nuvem) = await conectado();
      expect(nuvem.pedido, _minha);
      expect(nuvem.ajustes['okx_address'], _minha);
      expect(state.entries, hasLength(_carteira.length));
      expect(state.cardEntries, hasLength(3));
      expect(state.cardSpentInMonth(DateTime(2026, 12)),
          closeTo((0.18 + 4.60 + 17.27) * 5, 1e-6));
    });

    test('compra sem nome espera categoria, e nomear uma não muda as outras',
        () async {
      final (state, _) = await conectado();
      final compras = state.cardEntries;
      expect(compras.every(state.isUncategorized), isTrue);
      expect(compras.map(state.displayNameOf).toSet(), {OkxPay.nomePadrao});

      final google = compras.firstWhere((e) => e.txId == 'google');
      await state.setEntryOverrides(google,
          name: 'Google One', category: 'Assinaturas');

      expect(state.displayNameOf(google), 'Google One');
      expect(state.categoryOf(google), 'Assinaturas');
      final netflix = compras.firstWhere((e) => e.txId == 'netflix');
      expect(state.displayNameOf(netflix), OkxPay.nomePadrao);
      expect(state.isUncategorized(netflix), isTrue);
    });

    test('compra nova de mesmo valor herda nome e categoria como sugestão',
        () async {
      final (state, nuvem) = await conectado();
      final netflix = state.cardEntries.firstWhere((e) => e.txId == 'netflix');
      await state.setEntryOverrides(netflix,
          name: 'Netflix', category: 'Lazer', onlyThis: true);

      nuvem.lista = [
        ..._carteira,
        _t('netflix-jan', 4.60, para: OkxPay.cartao, dia: 20),
        _t('outra', 4.80, para: OkxPay.cartao, dia: 21),
      ];
      await state.sincronizarOkx();

      final nova = state.cardEntries.firstWhere((e) => e.txId == 'netflix-jan');
      expect(state.displayNameOf(nova), 'Netflix');
      expect(state.categoryOf(nova), 'Lazer');
      expect(state.isSuggestion(nova), isTrue);
      expect(state.isUncategorized(nova), isFalse);

      final outra = state.cardEntries.firstWhere((e) => e.txId == 'outra');
      expect(state.displayNameOf(outra), OkxPay.nomePadrao);
      expect(state.isSuggestion(outra), isFalse);

      // Corrigir a sugestão vale só para ela.
      await state.setEntryOverrides(nova, name: 'Spotify', onlyThis: true);
      expect(state.displayNameOf(nova), 'Spotify');
      expect(state.isSuggestion(nova), isFalse);
      expect(state.displayNameOf(netflix), 'Netflix');
    });

    test('o saldo da carteira entra no patrimônio e no disponível', () async {
      final (state, _) = await conectado();
      await Future<void>.delayed(Duration.zero);
      expect(state.okxSaldoUsd, closeTo(22.355019, 1e-9));
      expect(state.totalEquityUsd, closeTo(22.355019, 1e-9));
      expect(state.totalAvailableUsd, closeTo(22.355019, 1e-9));

      await state.removerCarteiraOkx();
      expect(state.okxSaldoUsd, isNull);
      expect(state.totalEquityUsd, 0);
    });

    test('a escolha da conta separa Bybit e OKX', () async {
      final (state, _) = await conectado();
      await Future<void>.delayed(Duration.zero);
      expect(state.bybitEquityUsd, 0);
      expect(state.bybitAvailableUsd, closeTo(0, 1e-9));
      expect(state.okxComprasNoMesUsd(DateTime(2026, 12)),
          closeTo(0.18 + 4.60 + 17.27, 1e-6));
      state.escolherContaNoInicio(ContaNoInicio.okx);
      expect(state.contaNoInicio, ContaNoInicio.okx);
    });

    test('os gastos seguem a conta escolhida, e o nível da Bybit não', () async {
      final (state, _) = await conectado();
      await state.salvarLancamentoManual(
        nome: 'Feira',
        valorBrl: 80,
        quando: DateTime(2026, 12, 10),
        categoria: 'Mercado',
      );
      final dez = DateTime(2026, 12);
      final okx = (0.18 + 4.60 + 17.27) * 5;

      expect(state.cardSpentInMonth(dez), closeTo(okx + 80, 1e-6));
      state.escolherContaNoInicio(ContaNoInicio.okx);
      expect(state.cardSpentInMonth(dez), closeTo(okx, 1e-6));
      expect(state.monthlySpending().single.value, closeTo(okx, 1e-6));
      state.escolherContaNoInicio(ContaNoInicio.bybit);
      expect(state.cardEntries, isEmpty);

      // O extrato segue a mesma escolha.
      expect(state.entries.where((e) => e.source == OkxPay.fonte), isEmpty);
      state.escolherContaNoInicio(ContaNoInicio.todas);
      expect(state.entries, hasLength(_carteira.length + 1));
      // O nível de cashback mede só o Bybit Card.
      expect(state.cardSpentUsdInMonth(dez), closeTo(80 / 5, 1e-6));
    });

    test('cashback OKX do mês: o que caiu e os 2% das compras', () async {
      final (state, _) = await conectado();
      final dez = DateTime(2026, 12);
      expect(state.okxCashbackNoMesUsd(dez), closeTo(1.365 + 8.635, 1e-9));
      expect(state.okxCashbackEsperadoNoMesUsd(dez),
          closeTo((0.18 + 4.60 + 17.27) * 0.02, 1e-9));
      expect(state.okxCashbackNoMesUsd(DateTime(2026, 11)), 0);
    });

    test('desconectar tira tudo do extrato', () async {
      final (state, nuvem) = await conectado();
      await state.removerCarteiraOkx();
      expect(state.entries, isEmpty);
      expect(state.okxAddress, isNull);
      expect(nuvem.ajustes['okx_address'], '');
    });

    test('endereço inválido é recusado sem consultar nada', () async {
      final nuvem = _Nuvem(_carteira);
      final state = AppState(cloud: nuvem, fx: _Cotacao())..lerSaldoOkx = _saldoFalso;
      expect(await state.salvarCarteiraOkx('minha frase secreta'), isNotNull);
      expect(nuvem.pedido, isNull);
      expect(state.okxAddress, isNull);
    });
  });

  group('Avisos de compra', () {
    Future<(AppState, _Nuvem)> conectado(String navegador) async {
      final nuvem = _Nuvem(_carteira);
      final state = AppState(cloud: nuvem, fx: _Cotacao())..lerSaldoOkx = _saldoFalso
        ..avisosDoNavegador = _Navegador(navegador);
      await state.salvarCarteiraOkx(_minha);
      return (state, nuvem);
    }

    test('ligar guarda a carteira e a inscrição do aparelho', () async {
      final (state, nuvem) = await conectado('{"endpoint":"https://push/x"}');
      expect(state.okxAvisos, isFalse);
      expect(await state.ativarAvisosOkx(), isNull);
      expect(state.okxAvisos, isTrue);
      expect(nuvem.aviso?.endereco, _minha);
      expect(nuvem.aviso?.inscricao['endpoint'], 'https://push/x');
    });

    test('permissão negada explica como liberar', () async {
      final (state, nuvem) = await conectado('Error: permissao-denied');
      expect(await state.ativarAvisosOkx(), contains('bloqueadas'));
      expect(state.okxAvisos, isNot(isTrue));
      expect(nuvem.aviso, isNull);
    });

    test('desconectar a carteira desliga os avisos', () async {
      final (state, nuvem) = await conectado('{"endpoint":"https://push/x"}');
      await state.ativarAvisosOkx();
      await state.removerCarteiraOkx();
      await Future<void>.delayed(Duration.zero);
      expect(nuvem.aviso, isNull);
      expect((state.avisosDoNavegador as _Navegador).desativado, isTrue);
    });
  });
}
