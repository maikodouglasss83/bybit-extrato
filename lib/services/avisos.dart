/// Notificações do navegador para os avisos de compra.
///
/// No navegador fala com as funções `window.extratoAvisos` do index.html; fora
/// dele (testes, Windows) não há notificação e tudo responde "sem suporte".
library;

export 'avisos/avisos_stub.dart'
    if (dart.library.js_interop) 'avisos/avisos_web.dart';

/// Chave pública dos avisos (VAPID). Pública de verdade: o navegador a usa só
/// para conferir que a notificação veio do nosso servidor. A privada fica nos
/// segredos do Supabase.
const chavePublicaDosAvisos =
    'BBi1gbRylRffjd8-i2d-fuPRY7uN8UuePkl-aRaewwkecEbOA9-kw87lfDZsJnEfW1Gz4pWKOzwUJAKFEsw9rW4';
