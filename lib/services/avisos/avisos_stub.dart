/// Sem navegador, sem notificação.
class AvisosDoNavegador {
  const AvisosDoNavegador();

  String situacao() => 'sem-suporte';

  Future<String> ativar(String chavePublica) async =>
      throw StateError('sem-suporte');

  Future<void> desativar() async {}
}
