// Bypass legacy 1-year immutable browser cache for unhashed Flutter font manifest & MaterialIcons.
(function () {
  var origFetch = window.fetch.bind(window);
  function bust(url) {
    if (
      (url.indexOf('FontManifest.json') !== -1 ||
        url.indexOf('MaterialIcons-Regular.otf') !== -1) &&
      url.indexOf('v=') === -1
    ) {
      return url + (url.indexOf('?') === -1 ? '?' : '&') + 'v=2';
    }
    return url;
  }
  window.fetch = function (input, init) {
    if (typeof input === 'string') {
      input = bust(input);
    } else if (input && typeof input.url === 'string') {
      var next = bust(input.url);
      if (next !== input.url) {
        input = new Request(next, input);
      }
    }
    return origFetch(input, init);
  };
})();
