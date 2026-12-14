import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';

/// Uma transferência de token da carteira OKX Pay, como a blockchain registra.
///
/// Vem da X Layer pela função intermediária do Supabase. Os valores ficam em
/// dólar (USDG, USDC, USDT): a conversão para real acontece na hora de montar
/// o extrato, com a cotação do momento.
class OkxTransfer {
  const OkxTransfer({
    required this.txId,
    required this.time,
    required this.from,
    required this.to,
    required this.amount,
    required this.symbol,
  });

  final String txId;
  final DateTime time;
  final String from;
  final String to;
  final double amount;
  final String symbol;

  factory OkxTransfer.fromJson(Map<String, dynamic> j) => OkxTransfer(
        txId: j['txId']?.toString() ?? '',
        time: DateTime.fromMillisecondsSinceEpoch(
          (j['time'] as num?)?.toInt() ?? int.tryParse('${j['time']}') ?? 0,
        ),
        from: (j['from']?.toString() ?? '').toLowerCase(),
        to: (j['to']?.toString() ?? '').toLowerCase(),
        amount: asDouble(j['amount']),
        symbol: j['symbol']?.toString() ?? '',
      );

  Map<String, dynamic> toJson() => {
        'txId': txId,
        'time': time.millisecondsSinceEpoch,
        'from': from,
        'to': to,
        'amount': amount,
        'symbol': symbol,
      };
}

/// Quem está do outro lado de cada transferência, no OKX Pay.
///
/// A blockchain não diz o que foi cada movimento, só os endereços. Estes foram
/// identificados comparando o explorador com o histórico do app da OKX.
class OkxPay {
  /// Para onde vai o dinheiro de cada compra no cartão, na liquidação.
  static const cartao = '0x2ad3901f1386abf3e784566124adfb8bb0c42b35';

  /// De onde vem o cashback ("Recomp. do cartão").
  static const cashback = '0x5075ff68a0efb54db13423ad924bd680327d305e';

  /// De onde vem o rendimento do saldo ("Recompensas").
  static const rendimento = '0xb092626fb84823df4930f1c3dc556a579b4d3315';

  /// De onde chega o dinheiro posto no Pay ("Adicionar USDG").
  static const deposito = '0x5bce0feefaacb858df0c9910e2f59f9d400afaa8';

  static const fonte = 'okx';

  /// O dólar digital (USDG) em que o saldo do Pay fica guardado.
  static const tokenUsdg = '0x4ae46a509f6b1d9056937ba4500cb143933d2dc8';
  static const _casasDoUsdg = 6;

  /// Nó público da X Layer. Ao contrário da API de histórico, aceita chamada
  /// direta do navegador e não pede chave: ler saldo é uma consulta simples.
  static final _rpc = Uri.parse('https://rpc.xlayer.tech');

  /// Saldo em USDG da carteira, lido da blockchain.
  ///
  /// Não desconta compras pendentes: elas só saem da carteira na liquidação.
  static Future<double> saldo(String endereco, {http.Client? cliente}) async {
    final semPrefixo = endereco.trim().toLowerCase().replaceFirst('0x', '');
    final pedido = {
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'eth_call',
      'params': [
        // balanceOf(endereco)
        {'to': tokenUsdg, 'data': '0x70a08231${semPrefixo.padLeft(64, '0')}'},
        'latest',
      ],
    };
    final c = cliente ?? http.Client();
    try {
      final r = await c
          .post(_rpc,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(pedido))
          .timeout(const Duration(seconds: 15));
      final corpo = jsonDecode(r.body) as Map<String, dynamic>;
      final hex = corpo['result']?.toString() ?? '';
      if (r.statusCode != 200 || !hex.startsWith('0x')) {
        throw StateError('A rede X Layer não devolveu o saldo.');
      }
      final unidades = BigInt.parse(hex.substring(2).isEmpty ? '0' : hex.substring(2), radix: 16);
      return unidades / BigInt.from(10).pow(_casasDoUsdg);
    } finally {
      if (cliente == null) c.close();
    }
  }

  /// Nome que aparece na compra até ganhar um apelido.
  static const nomePadrao = 'Cartão OKX';

  static final _formato = RegExp(r'^0x[0-9a-fA-F]{40}$');

  static bool enderecoValido(String endereco) =>
      _formato.hasMatch(endereco.trim());

  /// Monta os lançamentos do extrato a partir das transferências.
  ///
  /// [usdBrl] converte para real, a moeda das compras no resto do app: os
  /// totais somam os valores direto, então tudo precisa estar em real.
  static List<LedgerEntry> lancamentos(
    List<OkxTransfer> transferencias, {
    required String carteira,
    required double usdBrl,
  }) {
    final minha = carteira.trim().toLowerCase();
    final lista = <LedgerEntry>[];
    final vistos = <String>{};

    for (final t in transferencias) {
      if (t.amount <= 0) continue;
      final saiu = t.from == minha;
      final entrou = t.to == minha;
      if (saiu == entrou) continue;

      final outro = saiu ? t.to : t.from;
      final id = 'okx-${t.txId}-${saiu ? 'out' : 'in'}';
      if (!vistos.add(id)) continue;

      final emReais = t.amount * usdBrl;

      final LedgerKind tipo;
      String? nota;
      var neutro = false;
      if (saiu && outro == cartao) {
        tipo = LedgerKind.cardPurchase;
        nota = nomePadrao;
      } else if (entrou && outro == cartao) {
        tipo = LedgerKind.cardRefund;
        nota = nomePadrao;
      } else if (entrou && outro == cashback) {
        tipo = LedgerKind.bonus;
        nota = 'Cashback do cartão OKX';
      } else if (entrou && outro == rendimento) {
        tipo = LedgerKind.interest;
        nota = 'Rendimento OKX Pay';
      } else if (entrou && outro == deposito) {
        tipo = LedgerKind.deposit;
        nota = 'Dinheiro adicionado ao OKX Pay';
        // Vem do próprio bolso: não é receita.
        neutro = true;
      } else {
        tipo = saiu ? LedgerKind.transferOut : LedgerKind.transferIn;
        nota = 'OKX Pay';
      }

      lista.add(LedgerEntry(
        id: id,
        time: t.time,
        rawType: 'OKX',
        kind: tipo,
        coin: 'BRL',
        change: saiu ? -emReais : emReais,
        fee: 0,
        note: nota,
        neutral: neutro,
        txId: t.txId,
        source: fonte,
      ));
    }
    return lista;
  }
}
