// Leave existing Flutter-controlled clients running. Retire this old
// registration only after the last controlled client has closed.
self.addEventListener("activate", event => event.waitUntil(self.registration.unregister()));
