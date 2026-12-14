// Service worker só de notificações.
//
// De propósito, não guarda nada em cache nem intercepta requisições: o app
// continua sempre vindo da rede, como decidido no index.html. Ele existe
// porque o navegador só entrega notificações a um service worker.

self.addEventListener('install', function () {
  self.skipWaiting();
});

self.addEventListener('activate', function (event) {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('push', function (event) {
  var dados = {};
  try {
    dados = event.data ? event.data.json() : {};
  } catch (e) {
    dados = { body: event.data ? event.data.text() : '' };
  }
  event.waitUntil(
    self.registration.showNotification(dados.title || 'ExtratoCripto', {
      body: dados.body || '',
      icon: 'icons/Icon-192.png',
      badge: 'icons/Icon-192.png',
      tag: dados.tag,
      renotify: true,
      data: { url: self.registration.scope },
    })
  );
});

self.addEventListener('notificationclick', function (event) {
  event.notification.close();
  var destino = (event.notification.data && event.notification.data.url) ||
    self.registration.scope;
  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true })
      .then(function (janelas) {
        for (var i = 0; i < janelas.length; i++) {
          if (janelas[i].url.indexOf(destino) === 0 && 'focus' in janelas[i]) {
            return janelas[i].focus();
          }
        }
        return self.clients.openWindow(destino);
      })
  );
});
