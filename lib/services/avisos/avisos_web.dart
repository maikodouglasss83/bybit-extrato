import 'dart:js_interop';

@JS('extratoAvisos')
external _Avisos? get _avisos;

extension type _Avisos(JSObject _) implements JSObject {
  external JSString situacao();
  external JSPromise<JSString> ativar(JSString chavePublica);
  external JSPromise<JSAny?> desativar();
}

/// Ponte para `window.extratoAvisos`, definido no index.html.
class AvisosDoNavegador {
  const AvisosDoNavegador();

  /// 'granted', 'default', 'denied' ou 'sem-suporte'.
  String situacao() => _avisos?.situacao().toDart ?? 'sem-suporte';

  /// Pede permissão e devolve a inscrição do aparelho, em JSON.
  Future<String> ativar(String chavePublica) async {
    final avisos = _avisos;
    if (avisos == null) throw StateError('sem-suporte');
    final r = await avisos.ativar(chavePublica.toJS).toDart;
    return r.toDart;
  }

  Future<void> desativar() async {
    final avisos = _avisos;
    if (avisos == null) return;
    await avisos.desativar().toDart;
  }
}
