{{flutter_js}}
{{flutter_build_config}}

// Mount the book inside the home page's [data-book-host] element instead of
// taking over the whole page. Every path starts from the host's
// data-book-base, so the build works wherever the site serves it from.
// book-host.js loads this script once it has checked the host.
(function () {
  const host = document.querySelector('[data-book-host]');
  const base = host.dataset.bookBase;

  // Draw at no more than 2 device pixels per CSS pixel. Phones with 3x
  // screens would otherwise draw over twice as many pixels for every frame
  // of a turn, for a difference in sharpness that is hard to see.
  const own = Object.getOwnPropertyDescriptor(window, 'devicePixelRatio') ||
    Object.getOwnPropertyDescriptor(Window.prototype, 'devicePixelRatio');
  if (own && own.get && own.configurable !== false) {
    Object.defineProperty(window, 'devicePixelRatio', {
      configurable: true,
      get: () => Math.min(2, own.get.call(window)),
    });
  }

  _flutter.loader.load({
    config: {
      hostElement: host,
      entrypointBaseUrl: base,
      assetBase: base,
      canvasKitBaseUrl: base + 'canvaskit/',
      // Never fetch a fallback font from Google: a character the site's
      // fonts lack is looked for here, on the site itself, and not found.
      fontFallbackBaseUrl: base + 'no-fallback-fonts/',
    },
  });
})();
