// Keep the bootstrap ES5-parseable so unsupported WebViews can report failure.
(function () {
  // Navigation start -> engine ready, reported by the reader as `engine_page`.
  window.__engineStart = performance.now();
  var ua = navigator.userAgent || '';
  var platform = navigator.platform || '';
  console.log('ModuUA ' + ua);
  var chromeMatch = ua.match(/Chrome\/(\d+)/);
  var chromeVersion = chromeMatch ? parseInt(chromeMatch[1], 10) : null;
  var apple = /iPad|iPhone|iPod/.test(ua) ||
    (/Mac/.test(platform) && navigator.maxTouchPoints > 1) || /Mac OS X/.test(ua);
  var importing = /[?&]importing=true(?:&|$)/.test(window.location.search);
  var failed = false;
  var loading = true;

  function fail(name, message) {
    if (failed) return;
    failed = true;
    console.error(name + ': ' + message);
    var notice = document.createElement('p');
    notice.textContent = message;
    notice.style.cssText = 'padding:24px;white-space:pre-wrap';
    document.body.appendChild(notice);
    var sent = false;
    function notify() {
      if (sent || !window.flutter_inappwebview ||
          typeof window.flutter_inappwebview.callHandler !== 'function') return;
      sent = true;
      window.removeEventListener('flutterInAppWebViewPlatformReady', notify);
      window.flutter_inappwebview.callHandler(importing ? 'onImportError' : 'onReaderLoadError',
        { name: name, message: message });
    }
    window.addEventListener('flutterInAppWebViewPlatformReady', notify);
    notify();
  }

  if (!apple && chromeVersion !== null && chromeVersion < 70) {
    fail('UnsupportedWebView', 'Android WebView ' + chromeVersion +
      ' 不受支持，需要 70 或更新版本。请更新系统 WebView 后重试。\n' +
      'Android WebView 70 or newer is required. Update the system WebView and retry.');
    return;
  }

  function scriptError() {
    if (loading) fail('ReaderScriptError',
      '阅读引擎加载失败，请检查系统 WebView 版本并导出日志。\n' +
      'Reader engine failed to load. Check the system WebView version and export logs.');
  }
  window.addEventListener('error', scriptError);

  // Chapter/DOM failures are reported as a bare message by the native console
  // bridge, which hides where they came from. Log the stack of every uncaught
  // engine error so exported logs point at the exact module and line.
  window.addEventListener('error', function (event) {
    var error = event && event.error;
    if (!error) return;
    console.error('ModuJSError ' + (error.stack || error.message || error));
  });
  window.addEventListener('unhandledrejection', function (event) {
    var reason = event && event.reason;
    if (!reason) return;
    console.error('ModuJSPromise ' + (reason.stack || reason.message || reason));
  });

  function load(src, module) {
    return new Promise(function (resolve, reject) {
      var script = document.createElement('script');
      script.src = src;
      if (module) script.type = 'module';
      script.async = false;
      script.onload = function () { if (failed) reject(new Error('ReaderScriptError')); else resolve(); };
      script.onerror = function () { reject(new Error('ReaderScriptError')); };
      document.head.appendChild(script);
    });
  }

  // The engine only opens one book per page load, and the caller knows its
  // format. Reflowable (EPUB) books never touch PDF.js, so warming its 570 KB
  // bundle ahead of the reader delayed every EPUB open for nothing.
  var formatMatch = window.location.search.match(/docFormat=(?:%22)?([A-Za-z0-9]+)/);
  var docFormat = formatMatch ? formatMatch[1].toLowerCase() : '';
  var needsPdf = docFormat !== 'epub';

  var modern = apple || (chromeVersion !== null && chromeVersion >= 100);
  if (modern) {
    // PDF.js and the reader module graph are independent: fetch them
    // together and let book.js await the guard before parsing a PDF.
    window.__pdfjsReady = needsPdf
      ? load('./src/vendor/pdfjs/pdf.js', false)
      : Promise.resolve();
    window.__pdfjsReady.catch(function () {});
    Promise.all([window.__pdfjsReady, load('./src/book.js', true)])
      .then(function () {
        loading = false;
        window.removeEventListener('error', scriptError);
      })
      .catch(scriptError);
    return;
  }
  // Legacy bundle embeds its own PDF.js; keep the original serial order.
  load('./dist/pdf-legacy.js', false)
    .then(function () { return load('./dist/bundle.js', false); })
    .then(function () {
      loading = false;
      window.removeEventListener('error', scriptError);
    })
    .catch(scriptError);
})();
