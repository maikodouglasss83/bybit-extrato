import 'package:supabase_flutter/supabase_flutter.dart';

import '../models.dart';
import 'okx_pay.dart';
import 'supabase_config.dart';

/// Sincronização com o Supabase.
///
/// Guarda o que é seu — apelidos, categorias, ocultos, planejamento e o
/// arquivo de transações — para valer em todos os aparelhos.
///
/// A chave da Bybit não passa por aqui de propósito: ela dá acesso de leitura
/// à conta inteira, então fica só no cofre de cada dispositivo.
class CloudSync {
  SupabaseClient? _client;

  /// Liga o cliente. Sem configuração, o app segue funcionando offline.
  Future<void> init() async {
    if (!SupabaseConfig.enabled) return;
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.publishableKey,
    );
    _client = Supabase.instance.client;
  }

  bool get available => _client != null;

  Session? get _session => _client?.auth.currentSession;

  bool get signedIn => _session != null;

  String? get userEmail => _client?.auth.currentUser?.email;

  /// Nome e foto vindos da conta Google, quando houver.
  String? get userName {
    final dados = _client?.auth.currentUser?.userMetadata;
    final nome = dados?['full_name'] ?? dados?['name'];
    return nome?.toString();
  }

  String? get userAvatar =>
      _client?.auth.currentUser?.userMetadata?['avatar_url']?.toString();

  String? get _userId => _client?.auth.currentUser?.id;

  /// Avisa quando o usuário entra ou sai, para a tela acompanhar.
  Stream<AuthState>? get authChanges => _client?.auth.onAuthStateChange;

  /// Entra com a conta Google.
  ///
  /// No navegador isto leva a página inteira para o Google e volta com a
  /// sessão pronta — sem senha, sem e-mail, sem espera.
  Future<void> signInWithGoogle({String? redirectTo}) async {
    final client = _client;
    if (client == null) throw StateError('Sincronização não configurada.');
    await client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: redirectTo,
    );
  }

  /// Envia o link de acesso por e-mail. Sem senha para lembrar ou vazar.
  ///
  /// [redirectTo] é o endereço para onde o link devolve o usuário — precisa
  /// estar na lista de URLs permitidas do projeto.
  Future<void> sendMagicLink(String email, {String? redirectTo}) async {
    final client = _client;
    if (client == null) throw StateError('Sincronização não configurada.');
    await client.auth.signInWithOtp(
      email: email.trim(),
      emailRedirectTo: redirectTo,
    );
  }

  Future<void> signOut() async => _client?.auth.signOut();

  // -------------------------------------------------------------------------
  // Preferências
  // -------------------------------------------------------------------------

  /// Lê todos os ajustes guardados na nuvem, por chave.
  Future<Map<String, dynamic>> pullPreferences() async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return const {};

    final linhas = await client
        .from('preferencias')
        .select('chave, valor')
        .eq('user_id', userId);

    return {
      for (final linha in linhas as List)
        linha['chave'].toString(): linha['valor'],
    };
  }

  /// Grava um ajuste. O banco carimba a hora sozinho.
  Future<void> pushPreference(String chave, dynamic valor) async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return;

    await client.from('preferencias').upsert(
      {'user_id': userId, 'chave': chave, 'valor': valor},
      onConflict: 'user_id,chave',
    );
  }

  // -------------------------------------------------------------------------
  // OKX Pay
  // -------------------------------------------------------------------------

  /// Transferências da carteira OKX Pay na X Layer, pela função intermediária.
  ///
  /// A OKX não aceita chamadas vindas do navegador, então quem consulta é a
  /// função `okx-xlayer` do projeto. Ela só roda para quem está logado.
  Future<List<OkxTransfer>> okxTransfers(String endereco) async {
    final client = _client;
    if (client == null) throw StateError('Sincronização não configurada.');
    if (!signedIn) {
      throw StateError('Entre com a sua conta para sincronizar o OKX Pay.');
    }

    final FunctionResponse r;
    try {
      r = await client.functions.invoke(
        'okx-xlayer',
        body: {'address': endereco.trim()},
      );
    } on FunctionException catch (e) {
      final detalhe = e.details;
      final erro = detalhe is Map ? detalhe['erro'] : null;
      throw StateError(erro?.toString() ??
          'A função do OKX Pay respondeu ${e.status}.');
    }

    final dados = r.data;
    final lista = dados is Map ? dados['transfers'] : null;
    if (lista is! List) {
      throw StateError('Resposta inesperada da função do OKX Pay.');
    }
    return [
      for (final t in lista.whereType<Map>())
        OkxTransfer.fromJson(Map<String, dynamic>.from(t)),
    ];
  }

  /// Este usuário pediu avisos de compra no cartão OKX.
  Future<bool> avisoOkxAtivo() async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return false;
    final linhas = await client
        .from('avisos_okx')
        .select('user_id')
        .eq('user_id', userId);
    return (linhas as List).isNotEmpty;
  }

  /// Liga os avisos para este aparelho. Um por conta: o último aparelho a
  /// ligar é o que recebe.
  ///
  /// As compras já avisadas são esquecidas de propósito: a próxima conferência
  /// reaprende a carteira sem avisar o passado.
  Future<void> salvarAvisoOkx(
    String endereco,
    Map<String, dynamic> inscricao,
  ) async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) {
      throw StateError('Entre com a sua conta para ligar os avisos.');
    }
    await client.from('avisos_okx').upsert({
      'user_id': userId,
      'endereco': endereco,
      'inscricao': inscricao,
      'avisadas': null,
      'verificado_em': null,
      'atualizado_em': DateTime.now().toUtc().toIso8601String(),
    }, onConflict: 'user_id');
  }

  /// Troca a carteira conferida, sem mexer na inscrição do aparelho.
  Future<void> trocarCarteiraDoAviso(String endereco) async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return;
    await client.from('avisos_okx').update({
      'endereco': endereco,
      'avisadas': null,
      'atualizado_em': DateTime.now().toUtc().toIso8601String(),
    }).eq('user_id', userId);
  }

  Future<void> removerAvisoOkx() async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return;
    await client.from('avisos_okx').delete().eq('user_id', userId);
  }

  // -------------------------------------------------------------------------
  // Arquivo de transações
  // -------------------------------------------------------------------------

  /// Traz o arquivo inteiro — inclusive os meses que a Bybit já apagou.
  Future<List<LedgerEntry>> pullEntries() async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return const [];

    final linhas = await client
        .from('transacoes')
        .select('dados')
        .eq('user_id', userId)
        .order('ocorrido_em', ascending: false);

    return [
      for (final linha in linhas as List)
        LedgerEntry.fromCache(Map<String, dynamic>.from(linha['dados'] as Map)),
    ];
  }

  /// Todos os lançamentos manuais. Consulta à parte porque a lista completa
  /// pode passar do limite de linhas de uma resposta, e aqui uma linha que
  /// faltasse seria tomada por um lançamento excluído em outro aparelho.
  Future<List<LedgerEntry>> pullManualEntries() async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null) return const [];

    final linhas = await client
        .from('transacoes')
        .select('dados')
        .eq('user_id', userId)
        .like('id_lancamento', 'manual-%');

    return [
      for (final linha in linhas as List)
        LedgerEntry.fromCache(Map<String, dynamic>.from(linha['dados'] as Map)),
    ];
  }

  /// Apaga lançamentos da nuvem.
  Future<void> deleteEntries(List<String> ids) async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null || ids.isEmpty) return;

    await client
        .from('transacoes')
        .delete()
        .eq('user_id', userId)
        .inFilter('id_lancamento', ids);
  }

  /// Sobe os lançamentos. Repetir é inofensivo: a chave primária é o par
  /// usuário + lançamento, então reenviar apenas atualiza a mesma linha.
  Future<void> pushEntries(List<LedgerEntry> entries) async {
    final client = _client;
    final userId = _userId;
    if (client == null || userId == null || entries.isEmpty) return;

    // Em blocos, para não estourar o limite de tamanho da requisição.
    const tamanhoDoBloco = 400;
    for (var i = 0; i < entries.length; i += tamanhoDoBloco) {
      final bloco = entries.skip(i).take(tamanhoDoBloco).map((e) => {
            'user_id': userId,
            'id_lancamento': e.id,
            'ocorrido_em': e.time.toUtc().toIso8601String(),
            'dados': e.toJson(),
          });
      await client
          .from('transacoes')
          .upsert(bloco.toList(), onConflict: 'user_id,id_lancamento');
    }
  }
}
